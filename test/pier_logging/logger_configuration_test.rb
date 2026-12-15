require "test_helper"

class PierLogging::LoggerConfigurationTest < Minitest::Test
  subject { PierLogging::LoggerConfiguration.new }

  context "#sensitive_keywords" do
    should 'transform strings to regexps when adding them' do
      keyword = "blah"
      subject.sensitive_keywords = [keyword]
      assert_equal Regexp.new(keyword), subject.sensitive_keywords.first
    end

    should 'transform symbols to regexps when adding them' do
      keyword = :blah
      subject.sensitive_keywords = [keyword]
      assert_equal Regexp.new(keyword.to_s), subject.sensitive_keywords.first
    end

    should 'be able to add regexps' do
      keyword = /blah/
      subject.sensitive_keywords = [keyword]
      assert_equal keyword, subject.sensitive_keywords.first
    end
  end

  context "#sensitive_values" do
    should 'transform strings and symbols to regexps when adding them' do
      subject.sensitive_values = ["cpf-\\d+", :cnpj, /rg-\d+/]
      assert_equal [/cpf-\d+/, /cnpj/, /rg-\d+/], subject.sensitive_values
    end

    should 'add to the values already registered' do
      subject.sensitive_values = [/cpf-\d+/]
      subject.sensitive_values = ["cnpj"]
      assert_equal [/cpf-\d+/, /cnpj/], subject.sensitive_values
    end

    should 'not change the array it receives' do
      values = ["cpf-\\d+", :cnpj]
      subject.sensitive_values = values
      assert_equal ["cpf-\\d+", :cnpj], values
    end
  end
end
