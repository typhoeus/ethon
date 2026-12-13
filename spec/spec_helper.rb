# frozen_string_literal: true
$LOAD_PATH.unshift(File.dirname(__FILE__))
$LOAD_PATH.unshift(File.join(File.dirname(__FILE__), "..", "lib"))

require 'bundler'
require 'fileutils'
require 'tmpdir'
Bundler.setup
require "ethon"
require 'rspec'

require_relative 'support/localhost_server'
require_relative 'support/proxy_server'
require_relative 'support/server'
require_relative 'support/tls_certificate'

# TLS server used by specs that need real certificate information.
TEST_HTTPS_PORT = 3443
TEST_PROXY_PORT = 3444
# Ruby 2.6 may be built against an OpenSSL without TLS 1.3, in which case the
# option does not exist and TLS 1.3 is already unavailable.
TLS_NO_TLS1_3 = OpenSSL::SSL.const_defined?(:OP_NO_TLSv1_3) ? OpenSSL::SSL::OP_NO_TLSv1_3 : 0
TEST_TLS_DIR = Dir.mktmpdir("ethon-tls")
TEST_TLS_DIR_PID = Process.pid
# Specs fork, and a forked child would otherwise clean up the parent's files.
at_exit { FileUtils.remove_entry(TEST_TLS_DIR) if Process.pid == TEST_TLS_DIR_PID }

TEST_TLS_CERTIFICATE, TEST_TLS_KEY = TLSCertificate.generate("localhost")
TEST_TLS_CA_FILE = File.join(TEST_TLS_DIR, "server-ca.pem")
File.write(TEST_TLS_CA_FILE, TEST_TLS_CERTIFICATE.to_pem)

TEST_TLS_OTHER_CA_FILE = File.join(TEST_TLS_DIR, "other-ca.pem")
other_ca, = TLSCertificate.generate("other")
File.write(TEST_TLS_OTHER_CA_FILE, other_ca.to_pem)

TEST_MTLS_PORT = 3445
TEST_MTLS_CA_CERTIFICATE, TEST_MTLS_CA_KEY = TLSCertificate.generate_ca("Ethon Test CA")
TEST_MTLS_SERVER_CERTIFICATE, TEST_MTLS_SERVER_KEY = TLSCertificate.sign(
  "localhost",
  TEST_MTLS_CA_CERTIFICATE,
  TEST_MTLS_CA_KEY,
  :usage => "serverAuth",
  :subject_alt_name => "DNS:localhost"
)
TEST_MTLS_CLIENT_CERTIFICATE, TEST_MTLS_CLIENT_KEY = TLSCertificate.sign(
  "client",
  TEST_MTLS_CA_CERTIFICATE,
  TEST_MTLS_CA_KEY,
  :usage => "clientAuth"
)
TEST_MTLS_CA_FILE = File.join(TEST_TLS_DIR, "mtls-ca.pem")
File.write(TEST_MTLS_CA_FILE, TEST_MTLS_CA_CERTIFICATE.to_pem)
TEST_MTLS_CLIENT_CERT_FILE = File.join(TEST_TLS_DIR, "client.pem")
File.write(TEST_MTLS_CLIENT_CERT_FILE, TEST_MTLS_CLIENT_CERTIFICATE.to_pem)
TEST_MTLS_CLIENT_KEY_FILE = File.join(TEST_TLS_DIR, "client-key.pem")
File.write(TEST_MTLS_CLIENT_KEY_FILE, TEST_MTLS_CLIENT_KEY.to_pem)

# Ethon.logger = Logger.new($stdout).tap do |log|
#   log.level = Logger::DEBUG
# end

module EthonSpecHelpers
  def skip_on_windows(reason = "not supported on Windows")
    skip reason if Gem.win_platform?
  end

  def skip_on_macos(reason = "not supported on macOS")
    skip reason if FFI::Platform.mac?
  end
end

RSpec.configure do |config|
  config.include EthonSpecHelpers
  config.order = :random

  config.before(:suite) do
    # Initialize libcurl before any example can install a logger expectation;
    # otherwise the one-time init debug message depends on example order.
    Ethon::Curl.init
    LocalhostServer.new(TESTSERVER.new, 3001)
    LocalhostServer.new(
      TESTSERVER.new,
      TEST_HTTPS_PORT,
      :SSLEnable => true,
      :SSLCertificate => TEST_TLS_CERTIFICATE,
      :SSLPrivateKey => TEST_TLS_KEY
    )
    mtls_server_options = {
      :SSLEnable => true,
      :SSLCertificate => TEST_MTLS_SERVER_CERTIFICATE,
      :SSLPrivateKey => TEST_MTLS_SERVER_KEY,
      :SSLVerifyClient => OpenSSL::SSL::VERIFY_PEER | OpenSSL::SSL::VERIFY_FAIL_IF_NO_PEER_CERT,
      :SSLCACertificateFile => TEST_MTLS_CA_FILE
    }
    # macOS SecureTransport and OpenSSL 4.1 do not complete the TLS 1.3
    # client certificate exchange, so keep this server on TLS 1.2.
    mtls_server_options[:SSLOptions] = TLS_NO_TLS1_3 if TLS_NO_TLS1_3 > 0
    LocalhostServer.new(TESTSERVER.new, TEST_MTLS_PORT, mtls_server_options)
    LocalProxyServer.new(TEST_PROXY_PORT)
  end
end
