require "test_helper"

class PierLogging::Helpers::RedactorTest < Minitest::Test
  subject { PierLogging::Helpers::Redactor }

  context ".redact" do
    setup do
      PierLogging.logger_configuration.sensitive_keywords = [:sensitive_key]
    end
    context "with a hash" do
      setup do
        @hash = {
          sensitive_key: "Amar é fogo que arde sem se ver",
          not_sensitive: "Vai Rabetão tão tão no chão",
          password: "Que não seja imortal, posto que é chama"
        }
      end
      should "redact only sensitive stuff" do
        response = subject.redact(@hash)

        assert_equal "*", response[:sensitive_key]
        assert_equal "Vai Rabetão tão tão no chão", response[:not_sensitive]
        assert_equal "*", response[:password]
      end
    end

    context "with an array of hashs" do
      setup do
        @array = [
          {sensitive_key: "Amar é fogo que arde sem se ver"},
          {not_sensitive: "Vai Rabetão tão tão no chão"},
          {password: "Que não seja imortal, posto que é chama"}
        ]
      end
      should "redact only sensitive stuff" do
        response = subject.redact(@array)

        assert_equal "*", response[0][:sensitive_key]
        assert_equal "Vai Rabetão tão tão no chão", response[1][:not_sensitive]
        assert_equal "*", response[2][:password]
      end
    end

    context "with S3 presigned links" do
      setup do
        @url = "https://bucket.s3.sa-east-1.amazonaws.com/inspections/1/front.jpg"
        @link = "#{@url}?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIA%2F20261208%2Fsa-east-1%2Fs3%2Faws4_request" \
                "&X-Amz-Date=20261208T185400Z&X-Amz-Expires=900&X-Amz-SignedHeaders=host&X-Amz-Signature=abc123"
        @filtered = "#{@url}?[FILTERED]"
      end

      should "filter a link nested in a hash value" do
        response = subject.redact({ data: { attributes: { public_url: @link } } })

        assert_equal @filtered, response[:data][:attributes][:public_url]
      end

      should "filter a link nested in an array item" do
        response = subject.redact([{ steps: [[@link]] }])

        assert_equal @filtered, response[0][:steps][0][0]
      end

      should "keep scheme, host and path and replace only the query" do
        http_link = "http://bucket.s3.amazonaws.com/a/b/1.jpg?X-Amz-Signature=abc123"

        assert_equal @filtered, subject.redact(@link)
        assert_equal "http://bucket.s3.amazonaws.com/a/b/1.jpg?[FILTERED]", subject.redact(http_link)
      end

      should "keep the text after the first quote, apostrophe or space" do
        text = %(a "#{@link}", b '#{@link}', c #{@link} d)

        assert_equal %(a "#{@filtered}", b '#{@filtered}', c #{@filtered} d), subject.redact(text)
      end

      should "filter the whole query when ampersands are escaped" do
        escaped = "#{@url}?X-Amz-Algorithm=AWS4-HMAC-SHA256\\u0026X-Amz-Date=20261208T185400Z\\u0026X-Amz-Signature=abc123"
        response = subject.redact(%({"public_url":"#{escaped}"}))

        assert_equal %({"public_url":"#{@filtered}"}), response
        refute_includes response, "X-Amz-Signature"
      end

      should "filter every link in the same string" do
        other_link = "https://other.s3.amazonaws.com/x/2.png?X-Amz-Signature=def456"

        assert_equal "#{@filtered} e https://other.s3.amazonaws.com/x/2.png?[FILTERED]",
                     subject.redact("#{@link} e #{other_link}")
      end

      should "not change the objects it receives" do
        string = "ver #{@link}"
        hash = { public_url: @link.dup, nested: { public_urls: [@link.dup] } }
        array = [@link.dup, { public_url: @link.dup }]

        subject.redact(string)
        subject.redact(hash)
        subject.redact(array)

        assert_equal "ver #{@link}", string
        assert_equal({ public_url: @link, nested: { public_urls: [@link] } }, hash)
        assert_equal [@link, { public_url: @link }], array
      end

      should "keep a url whose query has no X-Amz- parameter" do
        url = "https://example.com/inspections?page=2&per_page=10"

        assert_equal url, subject.redact(url)
        assert_equal({ next: url }, subject.redact({ next: url }))
      end

      should "redact a sensitive key holding a link as a star" do
        response = subject.redact({ sensitive_key: @link, password: @link })

        assert_equal "*", response[:sensitive_key]
        assert_equal "*", response[:password]
      end

      should "filter a PUT upload link" do
        upload_link = "https://bucket.s3.sa-east-1.amazonaws.com/uploads/1.jpg?X-Amz-Algorithm=AWS4-HMAC-SHA256" \
                      "&X-Amz-Credential=AKIA%2F20261208&X-Amz-Date=20261208T185400Z&X-Amz-Expires=900" \
                      "&X-Amz-SignedHeaders=content-type%3Bhost&X-Amz-Signature=def456"

        assert_equal "https://bucket.s3.sa-east-1.amazonaws.com/uploads/1.jpg?[FILTERED]",
                     subject.redact({ upload_url: upload_link })[:upload_url]
      end

      should "keep values that are not strings, hashes or arrays" do
        error = StandardError.new(@link)
        values = [1, 1.5, :public_url, nil, true, error]

        assert_equal values, subject.redact(values)
        assert_same error, subject.redact(error)
        assert_equal @link, error.message
      end

      should "filter a frozen string without error" do
        frozen = "ver #{@link}".freeze

        assert_equal "ver #{@filtered}", subject.redact(frozen)
        assert_equal "ver #{@link}", frozen
      end

      should "not raise on invalid or incompatible encodings" do
        PierLogging.logger_configuration.sensitive_values = [/sigilo-ção-\d+/]
        invalid = "caf\xE9 #{@link}"
        utf16 = "café #{@link}".encode("UTF-16LE")
        binary = "café #{@link} sigilo-ção-1".b

        assert_equal "caf� #{@filtered}", subject.redact(invalid)
        assert_equal "café #{@filtered}", subject.redact(utf16)
        assert_equal "café #{@filtered} [FILTERED]", subject.redact(binary)
        assert_equal "caf\xE9 #{@link}".b, invalid.b
        assert_equal Encoding::UTF_16LE, utf16.encoding
        assert_equal Encoding::BINARY, binary.encoding
      end

      should "not raise on encodings without a converter to UTF-8" do
        windows1258 = "caf\xE9 #{@link}".force_encoding("Windows-1258")

        assert_equal "caf� #{@filtered}", subject.redact(windows1258)
        assert_equal Encoding::Windows_1258, windows1258.encoding
      end

      should "filter a url-encoded link" do
        encoded = "url=https%3A%2F%2Fb.s3.amazonaws.com%2Fa%2F1.jpg%3FX-Amz-Credential%3DAKIA%26X-Amz-Signature%3Dabc"
        response = subject.redact({ href: "http://example.org/callback?#{encoded}", query_string: encoded })

        assert_equal "url=https%3A%2F%2Fb.s3.amazonaws.com%2Fa%2F1.jpg%3F[FILTERED]", response[:query_string]
        assert_equal "http://example.org/callback?[FILTERED]", response[:href]
      end

      should "filter links with escaped slashes or an uppercase scheme" do
        escaped = '{"public_url":"https:\/\/bucket.s3.amazonaws.com\/a\/1.jpg?X-Amz-Signature=abc123"}'
        uppercase = "HTTPS://BUCKET.S3.AMAZONAWS.COM/a/1.jpg?X-Amz-Signature=abc123"

        assert_equal '{"public_url":"https:\/\/bucket.s3.amazonaws.com\/a\/1.jpg?[FILTERED]"}', subject.redact(escaped)
        assert_equal "HTTPS://BUCKET.S3.AMAZONAWS.COM/a/1.jpg?[FILTERED]", subject.redact(uppercase)
      end

      should "filter a link encoded more than once" do
        jpg = "https://b.s3.amazonaws.com/a/1.jpg"
        double = "#{jpg}%253FX-Amz-Algorithm%253DAWS4%2526X-Amz-Credential%253DAKIA%2526X-Amz-Signature%253Dabc999"
        double_after_amp = "#{jpg}%253Fexpires%253D900%2526X-Amz-Signature%253Dabc999"
        triple = "#{jpg}%25253fX-Amz-Algorithm%25253DAWS4%252526X-Amz-Signature%25253Dabc999"

        assert_equal "url=#{jpg}%253F[FILTERED]", subject.redact("url=#{double}")
        assert_equal "#{jpg}%253F[FILTERED]", subject.redact(double_after_amp)
        assert_equal "#{jpg}%25253f[FILTERED]", subject.redact(triple)
        assert_equal "http://app/cb?[FILTERED]", subject.redact("http://app/cb?next=#{double}")
      end

      should "keep X-Amz- outside a query parameter name" do
        [
          "https://example.com/X-Amz-docs?page=2",
          "https://b.s3.amazonaws.com/docs/X-Amz-guide.pdf",
          "https://example.com/search?q=X-Amz-Date",
          "missing header X-Amz-Date in request"
        ].each do |text|
          assert_equal text, subject.redact(text)
        end
      end

      should "filter a link used as a hash key" do
        PierLogging.logger_configuration.sensitive_values = [/segredo-\w+/]
        token_link = "#{@url}?X-Amz-Security-Token=abc999"
        hash = { "thumbnails" => { @link => "200" }, token_link => "x", "segredo-123" => 1, 7 => "seven" }

        response = subject.redact(hash)

        assert_equal({ @filtered => "200" }, response["thumbnails"])
        assert_equal "*", response[@filtered]
        assert_equal 1, response["[FILTERED]"]
        assert_equal "seven", response[7]
        refute_includes response.to_s, "X-Amz-"
        assert_equal({ @link => "200" }, hash["thumbnails"])
      end

      should "redact a 1 MB string without separators in under one second" do
        prefix = "http://a/X-Amz-" * 69_906
        started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        response = subject.redact("#{prefix}?X-Amz-Signature=abc123")
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at

        assert_equal "#{prefix}?[FILTERED]", response
        assert_operator elapsed, :<, 1
      end

      should "redact a 1 MB non-ASCII string without separators in under one second" do
        encoded_query = "é" * 300_000 + "%" + "25" * 200_000 + "3F"
        repeated_marker = "é" * 300_000 + "X-Amz-" * 70_000
        started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        encoded_response = subject.redact("#{encoded_query}X-Amz-S=1")
        marker_response = subject.redact(repeated_marker)
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at

        assert_equal "#{encoded_query}[FILTERED]", encoded_response
        assert_equal repeated_marker, marker_response
        assert_operator elapsed, :<, 1
      end
    end

    context "with sensitive_values" do
      setup do
        PierLogging.logger_configuration.sensitive_values = [/segredo-\w+/]
      end

      should "replace each match with FILTERED" do
        assert_equal "a [FILTERED] b [FILTERED]", subject.redact("a segredo-abc b segredo-xyz")
        assert_equal({ note: "[FILTERED] ok" }, subject.redact({ note: "segredo-123 ok" }))
      end
    end
  end
end
