# Requiring only the part that we need
require 'facets/hash/traverse'

module PierLogging
  module Helpers
    class Redactor
      REDACT_REPLACE_KEYS = [
        /passw(or)?d/i,
        /^pw$/,
        /^pass$/i,
        /secret/i,
        /token/i,
        /api[-._]?key/i,
        /session[-._]?id/i,
        /^connect\.sid$/,
        /authorization/i
      ].freeze
      REDACT_REPLACE_BY = '*'.freeze
      S3_PRESIGNED_MARKER = 'X-Amz-'.freeze
      TOKEN = /[^"'\s]+/
      QUERY_PARAM_DELIMITER = /(?:[?&]|\\u0026)\z/i
      QUERY_START = /\?|%(?:25)*+3F/i
      REDACT_VALUE_REPLACE_BY = '[FILTERED]'.freeze

      class << self
        def redact(obj, replace_keys = nil, replace_by = REDACT_REPLACE_BY)
          replace_keys ||= sensitive_keywords
          if obj.is_a?(Array)
            redact_array(obj, replace_keys, replace_by)
          elsif obj.is_a?(Hash)
            redact_hash(obj, replace_keys, replace_by)
          elsif obj.is_a?(String)
            redact_string(obj)
          elsif obj.respond_to?(:to_hash)
            redact_hash(obj.to_hash, replace_keys, replace_by)
          else
            obj
          end
        end

        private

        def sensitive_keywords
            REDACT_REPLACE_KEYS + PierLogging.logger_configuration.sensitive_keywords
        end

        def redact_string(str)
          str = utf8(str)
          str = filter_presigned_queries(str) if str.include?(S3_PRESIGNED_MARKER)
          PierLogging.logger_configuration.sensitive_values.reduce(str) do |s, re|
            s.match?(re) ? s.gsub(re, REDACT_VALUE_REPLACE_BY) : s
          end
        end

        def filter_presigned_queries(str)
          str.gsub(TOKEN) do |token|
            next token unless token.include?(S3_PRESIGNED_MARKER)

            # Byte offsets: character offsets on multibyte strings make each index call O(n).
            bytes = token.b
            param = presigned_param_index(bytes)
            next token unless param

            query = QUERY_START.match(bytes)
            token.byteslice(0, query && query.begin(0) < param ? query.end(0) : param) + REDACT_VALUE_REPLACE_BY
          end
        end

        def presigned_param_index(token)
          position = -1
          while (position = token.index(S3_PRESIGNED_MARKER, position + 1))
            return position if QUERY_PARAM_DELIMITER.match?(token[[position - 6, 0].max...position]) ||
                               percent_encoded_delimiter_before?(token, position)
          end
        end

        def percent_encoded_delimiter_before?(token, position)
          start = position - 2
          return false unless start.positive? && %w[3F 26].include?(token[start, 2].upcase)

          start -= 2 while start >= 3 && token[start - 2, 2] == '25'
          token[start - 1] == '%'
        end

        def utf8(str)
          return str if str.ascii_only? || (str.encoding == Encoding::UTF_8 && str.valid_encoding?)
          return str.dup.force_encoding(Encoding::UTF_8).scrub if [Encoding::UTF_8, Encoding::BINARY].include?(str.encoding)

          str.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
        rescue Encoding::ConverterNotFoundError
          str.b.force_encoding(Encoding::UTF_8).scrub
        end

        def redact_array(arr, replace_keys, replace_by = REDACT_REPLACE_BY)
          raise StandardError, 'Could not redact_array for non-array objects' unless arr.is_a? Array
          arr.map { |el| redact(el, replace_keys, replace_by) }
        end

        def redact_hash(hash, replace_keys, replace_by = REDACT_REPLACE_BY)
          raise StandardError, 'Could not redact_hash for non-hash objects' unless hash.is_a? Hash
          hash.traverse do |k,v|
            key = utf8(k.to_s)
            should_redact = replace_keys.any?{ |regex| regex.match?(key) }
            logged_key = k.is_a?(String) ? redact_string(k) : k
            if (should_redact)
              [logged_key, replace_by]
            else
              case v
              when Array then [logged_key, redact_array(v, replace_keys, replace_by)]
              when String then [logged_key, redact_string(v)]
              else
                [logged_key, v]
              end
            end
          end
        end
      end
    end
  end
end
