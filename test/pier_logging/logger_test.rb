require "test_helper"

class PierLogging::LoggerTest < Minitest::Test
  subject { PierLogging::Logger.new($stdout) }

  context "#_log" do
    setup do
      @message = "User logged in"
      @ex = StandardError.new("Rebimboca da parafuseta")
      @data = {
        username: "brunodamassa",
        password: "Gruyere"
      }
    end

    context "logging message and data" do
      should "log stuff with redacted data" do
        log = capture_log { subject.debug(@message, @data) }

        assert_equal "*", log["fields"]["password"]
        assert_equal "brunodamassa", log["fields"]["username"]
      end
    end

    context "loggin only data" do
      should "log stuff with redacted data" do
        log = capture_log { subject.warn(@data) }

        assert_equal "*", log["fields"]["password"]
        assert_equal "brunodamassa", log["fields"]["username"]
      end
    end

    context "logging an exception" do
      should "log correctly" do
        log = capture_log { subject.info(@ex) }

        assert_equal "Rebimboca da parafuseta", log["message"]
        assert_equal "StandardError", log["fields"]["err"]["name"]
        assert_equal "Rebimboca da parafuseta", log["fields"]["err"]["message"]
      end
    end

    context "with an S3 presigned link" do
      setup do
        @url = "https://bucket.s3.sa-east-1.amazonaws.com/inspections/1/front.jpg"
        @link = "#{@url}?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIA%2F20261208&X-Amz-Signature=abc123"
      end

      should "log the message with the query filtered" do
        out, _ = capture_io { subject.info("ver #{@link} fim") }

        assert_equal "ver #{@url}?[FILTERED] fim", JSON.parse(out)["message"]
        refute_includes out, "X-Amz-"
      end

      should "log kwargs with the query filtered" do
        out, _ = capture_io { subject.warn("Could not update picture coordinates", image_url: @link, picture_id: 1) }
        log = JSON.parse(out)

        assert_equal "#{@url}?[FILTERED]", log["fields"]["image_url"]
        assert_equal 1, log["fields"]["picture_id"]
        refute_includes out, "X-Amz-"
      end

      should "log a WaterDrop payload text without X-Amz-" do
        text = '[waterdrop-1] {topic: "inspection-request-picture-analysis", payload: "\u0000\u0000H\u0006' \
               'https://bucket.s3.sa-east-1.amazonaws.com/x/1.jpg?X-Amz-Algorithm=AWS4-HMAC-SHA256' \
               '&X-Amz-Credential=AKIA%2F20261208&X-Amz-Signature=abc123", key: "k"}'
        out, _ = capture_io { subject.debug(text) }

        expected = '[waterdrop-1] {topic: "inspection-request-picture-analysis", payload: "\u0000\u0000H\u0006' \
                   'https://bucket.s3.sa-east-1.amazonaws.com/x/1.jpg?[FILTERED]", key: "k"}'
        assert_equal expected, JSON.parse(out)["message"]
        refute_includes out, "X-Amz-"
      end

      should "log a block message with the query filtered" do
        out, _ = capture_io { subject.info { "Redirected to #{@link}" } }

        assert_equal "Redirected to #{@url}?[FILTERED]", JSON.parse(out)["message"]
        refute_includes out, "X-Amz-"
      end

      should "log an exception with the query filtered and keep its class and backtrace" do
        ex = StandardError.new("bad URI: #{@link}")
        ex.set_backtrace(["app.rb:1"])
        out, _ = capture_io { subject.error(ex) }
        log = JSON.parse(out)

        assert_equal "bad URI: #{@url}?[FILTERED]", log["message"]
        assert_equal(
          { "name" => "StandardError", "message" => "bad URI: #{@url}?[FILTERED]", "stack" => "app.rb:1" },
          log["fields"]["err"]
        )
        refute_includes out, "X-Amz-"
      end

      should "log child logger fields with the query filtered" do
        out, _ = capture_io { subject.child(url: @link, password: "Gruyere").info("child") }
        log = JSON.parse(out)

        assert_equal "#{@url}?[FILTERED]", log["fields"]["url"]
        assert_equal "*", log["fields"]["password"]
        refute_includes out, "X-Amz-"
      end

      should "log with_fields with the query filtered" do
        out, _ = capture_io do
          subject.with_fields = { url: @link }
          subject.info("with fields")
        end

        assert_equal "#{@url}?[FILTERED]", JSON.parse(out)["fields"]["url"]
        assert_equal({ url: @link }, subject.with_fields)
        refute_includes out, "X-Amz-"
      end

      should "log fields with non-string keys" do
        key = Object.new
        def key.=~(_other)
          raise NoMethodError, "undefined method `=~' (removed in Ruby 3.2)"
        end

        def key.to_s
          "custom"
        end

        out, _ = capture_io do
          subject.with_fields = { 2 => "b" }
          subject.child(1 => "a", key => @link).info("non-string keys")
        end
        fields = JSON.parse(out)["fields"]

        assert_equal "a", fields["1"]
        assert_equal "b", fields["2"]
        assert_equal "#{@url}?[FILTERED]", fields["custom"]
      end
    end
  end

  private

  def capture_log(&block)
    out, _ = capture_io do
      yield
    end
    JSON.parse(out)
  end
end
