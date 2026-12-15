
module PierLogging
  class Logger < Ougai::Logger
    include ActiveSupport::LoggerThreadSafeLevel
    include ActiveSupport::LoggerSilence if defined?(ActiveSupport::LoggerSilence)

    def initialize(*args)
      super
      after_initialize if respond_to?(:after_initialize) && ActiveSupport::VERSION::MAJOR < 6
    end

    def create_formatter
      PierLogging.logger_configuration.formatter
    end

    private

    def write(severity, args, fields, hooks)
      super(severity, args, redact_data(fields), hooks)
    end

    # Redacts after Ougai serializes exceptions, so their messages are filtered too.
    def to_item(args)
      redact_data(super)
    end

    def redact_data(data)
      PierLogging::Helpers::Redactor.redact(data)
    end
  end
end
