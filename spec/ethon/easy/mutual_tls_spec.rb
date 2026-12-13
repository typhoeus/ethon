# frozen_string_literal: true
require 'spec_helper'

describe "mutual TLS" do
  let(:easy) do
    Ethon::Easy.new(
      :url => "https://localhost:#{TEST_MTLS_PORT}/",
      :noproxy => "*",
      :cainfo => TEST_MTLS_CA_FILE
    )
  end

  after { easy.cleanup }

  it "accepts a client certificate signed by the server's CA" do
    easy.sslcert = TEST_MTLS_CLIENT_CERT_FILE
    easy.sslkey = TEST_MTLS_CLIENT_KEY_FILE
    easy.verbose = true
    Ethon.logger.level = Logger::DEBUG
    warn "DEBUG #{{
      :ruby => RUBY_VERSION,
      :openssl => OpenSSL::OPENSSL_LIBRARY_VERSION,
      :curl => Ethon::Curl.version,
      :cert => TEST_MTLS_CLIENT_CERTIFICATE.subject.to_s,
      :signature => TEST_MTLS_CLIENT_CERTIFICATE.signature_algorithm,
      :key_bits => TEST_MTLS_CLIENT_KEY.n.num_bits,
      :key_head => File.readlines(TEST_MTLS_CLIENT_KEY_FILE).first.strip,
      :cert_head => File.readlines(TEST_MTLS_CLIENT_CERT_FILE).first.strip
    }.inspect}"
    easy.perform

    expect(easy.return_code).to eq(:ok)
    expect(easy.response_code).to eq(200)
  end

  it "rejects a client without a certificate" do
    easy.perform

    expect(easy.return_code).not_to eq(:ok)
    expect(easy.response_code).to eq(0)
  end
end
