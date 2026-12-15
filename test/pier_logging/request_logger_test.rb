require "test_helper"

class PierLogging::RequestLoggerTest < Minitest::Test
  subject { PierLogging::RequestLogger.new(mock, @logger) }

  context "#log" do
    setup do
      PierLogging.logger_configuration.sensitive_keywords = [:blah]
      PierLogging.request_logger_configuration.enabled = true
      @output = StringIO.new
      @logger = PierLogging::Logger.new(@output)
      @env_mock = Rack::MockRequest.env_for
      body = {blah: "foo", bluh: "plaft"}
      @args = [@env_mock, "status", {"Content-type": "12"}, body, Time.now, Time.now]
    end

    teardown do
      PierLogging.request_logger_configuration.enabled = false
    end

    context 'when sensitive keyword is at root' do
      should "redact sensitive keywords" do
        subject.log(@args)

        redacted_body = logged_response_body
        assert_equal "*", redacted_body["blah"]
        assert_equal "plaft", redacted_body["bluh"]
      end
    end

    context 'when sensitive keyword is nested in array' do
      setup do
        body = {blirgh: [{blah: "foo"}, {bluh: "plaft"}]}
        @args = [@env_mock, "status", {"Content-type": "12"}, body, Time.now, Time.now]
      end
      should "redact sensitve keywords" do
        subject.log(@args)

        redacted_body = logged_response_body
        assert_equal "*", redacted_body["blirgh"][0]["blah"]
        assert_equal "plaft", redacted_body["blirgh"][1]["bluh"]
      end
    end

    context "when the body has S3 presigned links" do
      setup do
        @host = "https://bucket.s3.sa-east-1.amazonaws.com"
        @query = "X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIA%2F20261208&X-Amz-Signature=abc123"
        @json_api_body = {
          data: {
            id: "1",
            type: "inspection_step",
            attributes: {
              public_url: "#{@host}/steps/1/front.jpg?#{@query}",
              upload_url: "#{@host}/uploads/1/front.jpg?#{@query}&X-Amz-SignedHeaders=content-type%3Bhost",
              public_urls: ["#{@host}/steps/1/a.jpg?#{@query}", "#{@host}/steps/1/b.jpg?#{@query}"]
            }
          }
        }
      end

      should "log each link with the query filtered" do
        subject.log([@env_mock, 200, {"Content-Type" => "application/json"}, [JSON.generate(@json_api_body)], Time.now, Time.now])

        attributes = logged_response_body["data"]["attributes"]
        assert_equal "#{@host}/steps/1/front.jpg?[FILTERED]", attributes["public_url"]
        assert_equal "#{@host}/uploads/1/front.jpg?[FILTERED]", attributes["upload_url"]
        assert_equal ["#{@host}/steps/1/a.jpg?[FILTERED]", "#{@host}/steps/1/b.jpg?[FILTERED]"], attributes["public_urls"]
        refute_includes @output.string, "X-Amz-"
      end

      should "return the body to the client unchanged" do
        json = JSON.generate(@json_api_body)
        raw_text = "ver #{@host}/steps/1/front.jpg?#{@query}"

        hash_body, hash_log = call_app_returning(@json_api_body)
        grape_body, grape_log = call_app_returning([json.dup])
        raw_body, raw_log = call_app_returning([raw_text.dup])

        assert_equal "#{@host}/steps/1/front.jpg?#{@query}", hash_body[:data][:attributes][:public_url]
        assert_equal ["#{@host}/steps/1/a.jpg?#{@query}", "#{@host}/steps/1/b.jpg?#{@query}"],
                     hash_body[:data][:attributes][:public_urls]
        assert_equal [json], grape_body
        assert_equal [raw_text], raw_body
        [hash_log, grape_log, raw_log].each do |log|
          assert_includes log, "front.jpg?[FILTERED]"
          refute_includes log, "X-Amz-"
        end
      end

      should "log a link used as a key with the query filtered" do
        link = "#{@host}/steps/1/thumb.jpg?#{@query}"
        json = JSON.generate({ thumbnails: { link => "200" } })

        client_body, log = call_app_returning([json.dup])

        assert_equal({ "#{@host}/steps/1/thumb.jpg?[FILTERED]" => "200" },
                     JSON.parse(log)["fields"]["response"]["body"]["thumbnails"])
        refute_includes log, "X-Amz-"
        assert_equal [json], client_body
      end
    end

    context "when the body has invalid bytes" do
      should "still log the request line" do
        link = "https://bucket.s3.sa-east-1.amazonaws.com/steps/1/front.jpg?X-Amz-Signature=abc123"
        subject.log([@env_mock, 200, {"Content-Type" => "text/plain"}, ["caf\xE9 #{link}"], Time.now, Time.now])

        log = JSON.parse(@output.string)
        assert_equal "info", log["level"]
        assert_equal "GET http://example.org/", log["message"]
        assert_equal "caf� https://bucket.s3.sa-east-1.amazonaws.com/steps/1/front.jpg?[FILTERED]",
                     log["fields"]["response"]["body"]
      end

      should "still log the request line when a key has invalid bytes" do
        link = "https://bucket.s3.sa-east-1.amazonaws.com/steps/1/front.jpg?X-Amz-Signature=abc123"
        env = Rack::MockRequest.env_for("/", method: "POST", input: %({"caf\xE9":"#{link}"}))
        subject.log([env, 200, {"Content-Type" => "application/json"}, ["{}"], Time.now, Time.now])

        log = JSON.parse(@output.string.scrub)
        assert_equal "info", log["level"]
        assert_equal "POST http://example.org/", log["message"]
        assert_equal ["https://bucket.s3.sa-east-1.amazonaws.com/steps/1/front.jpg?[FILTERED]"],
                     log["fields"]["request"]["body"].values
      end
    end
  end

  private

  def logged_response_body
    JSON.parse(@output.string)["fields"]["response"]["body"]
  end

  def call_app_returning(body)
    output = StringIO.new
    app = ->(_env) { [200, {"Content-Type" => "application/json"}, body] }
    _, _, client_body = PierLogging::RequestLogger.new(app, PierLogging::Logger.new(output)).call(@env_mock)
    [client_body, output.string]
  end
end
