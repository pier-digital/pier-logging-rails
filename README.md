# PierLogging

A gem developed by [PIER](https://www.pier.digital/) to standardize our logs (request and general-purpose)

## Installation

Add this line to your application's Gemfile:

```ruby
gem 'pier_logging'
```

And then execute:

    $ bundle

Or install it yourself as:

    $ gem install pier_logging

## Usage

- Create an initializer at `config/initializers/pier_logging.rb` to configure the gem.
- Configure General-purpose logging, Request logging and register the request logger rails middleware.
- Configure your logger on `config/application.rb` to use `PierLogging::Logger`

### General-purpose logging

Use `PierLogging.configure_logger` block to configure general-purpose logs. Accepted configs are:

| config             | Required | Type                                 | Default                            |
| ------------------ | --------:| ------------------------------------:| ----------------------------------:|
| app_name           | true     | string                               | nil                                |
| env                | true     | string                               | nil                                |
| formatter          | false    | `Ougai::Formatters::Base`            | `PierLogging::Formatter::Json.new` |
| sensitive_keywords | false    | array of symbols, strings or regexps | `[]` (added to `REDACT_REPLACE_KEYS` in redactor.rb) |
| sensitive_values   | false    | array of symbols, strings or regexps | `[]` (applied after the built-in S3 presigned link filter) |

The value of a key that matches `sensitive_keywords` is logged as `*`. Each part of a logged string that matches `sensitive_values` is logged as `[FILTERED]`. Both settings add to the values already registered. `sensitive_values` patterns run on every logged string and are the service's responsibility: avoid patterns with catastrophic backtracking (e.g. nested or adjacent unbounded quantifiers), because Ruby before 3.2 has no linear-time regex guarantee.

#### S3 presigned link filter

`PierLogging::Logger` filters the query string of S3 presigned links (URLs whose query has an `X-Amz-` parameter), with no configuration. It covers logs written with `trace`, `debug`, `info`, `warn`, `error`, `fatal` and `unknown`: messages (block messages included), messages and backtraces of logged exceptions, hash values, array items, `child` and `with_fields` fields, and request log bodies. Scheme, host and path are kept:

```
https://bucket.s3.sa-east-1.amazonaws.com/photos/1.jpg?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=...&X-Amz-Signature=...
https://bucket.s3.sa-east-1.amazonaws.com/photos/1.jpg?[FILTERED]
```

The filter works on each run of text between `"`, `'` or whitespace that has an `X-Amz-` query parameter, that is, `X-Amz-` right after `?`, `&`, `%3F`, `%26` or `&`. `%3F` and `%26` may be encoded more than once (`%253F`, `%2526`, `%25253F`...). Everything after the first `?` or (encoded) `%3F` that comes before that parameter becomes `[FILTERED]`. Without such a `?` or `%3F`, the text from the parameter to the end of the run becomes `[FILTERED]`. `X-Amz-` elsewhere (in a path, in a parameter value or in plain text) is kept.

`<<` writes straight to the log device and bypasses all redaction, by key and by value. `add` also bypasses it with ActiveSupport 7.0 or older, where `ActiveSupport::LoggerThreadSafeLevel#add` writes straight to the device; from ActiveSupport 7.1 on, `add` goes through the same redaction as `info`.

### Request logging

Use `PierLogging.configure_request_logger` block to configure request logs. Accepted configs are:

| config           | Required | Type            | Default    |
| ---------------- | --------:| ---------------:| ----------:|
| enabled          | false    | boolean         | false      |
| user_info_getter | true     | block (headers) | nil        |

The block passed to `user_info_getter` receives the headers of the request so you can use your headers to define the username or role. 

You have at your disposal the following helper methods:

- has_basic_credentials(headers): checks if there are basic auth credentials in the header
- get_basic_credentials_user(headers): get the user from the basic auth credential

### Example

```ruby
# config/initializers/pier_logging.rb

PierLogging.configure_logger do |config|
  config.app_name = Rails.application.class.module_parent_name.underscore.dasherize
  config.env = Rails.env
  config.formatter = Rails.env.production? ? PierLogging::Formatter::Json.new : 
    PierLogging::Formatter::Readable.new
end 

PierLogging.configure_request_logger do |config|
  config.user_info_getter do |headers|
    if headers['MY-USER-HEADER'].present?
      { username: headers['MY-USER-HEADER']  }
    elsif has_basic_credentials?(headers)
      { username: get_basic_credentials_user(headers) }
    else
      { username: 'anonymous' }
    end
  end
  config.enabled = ENV.fetch('REQUEST_LOG_ENABLED', 'true') == 'true'
end

Rails.application.config.middleware.use PierLogging::RequestLogger, PierLogging::Logger.new(STDOUT)
```

```ruby
# config/application.rb

# ...
config.logger = PierLogging::Logger.new(STDOUT)
# ...
```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/pier-digital/pier_logging.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
