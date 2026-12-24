require 'spec_helper'
require 'json'

describe 'TokenVerifier how long a verification key is trusted' do
  let(:fixtures) { JSON.parse(File.read(File.join(__dir__, 'fixtures', 'pqc-fixtures.json'))) }
  let(:token) { fixtures['tokens']['validEdDSA']['token'] }
  let(:jwks_with_key) { fixtures['jwks']['jwksAllWithAlg'] }
  let(:hour) { 60 * 60 }
  let(:minute) { 60 }

  let(:now) { { seconds: 1_900_000_000.0 } }
  let(:requests) { [] }
  let(:verifier) do
    AuthressSdk::TokenVerifier.new.tap { |token_verifier| token_verifier.key_cache.clock = -> { now[:seconds] } }
  end

  before do
    Typhoeus::Config.block_connection = true
  end
  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  def serve(code:, body:)
    fixtures['jwksUrls'].each_value do |url|
      Typhoeus.stub(url) do |request|
        requests << request.url
        Typhoeus::Response.new(code: code, body: body)
      end
    end
  end

  def outcome(verifier, token)
    verifier.verify_token(fixtures['customDomain'], token)
    'accepted'
  rescue StandardError => error
    error
  end

  it 'asks for the JWKS once for a token verified every minute for an hour' do
    serve(code: 200, body: JSON.generate(jwks_with_key))
    60.times do
      expect(outcome(verifier, token)).to eq('accepted')
      now[:seconds] += minute
    end

    expect(requests.length).to eq(1)
  end

  it 'rejects the token an hour later when the key was deleted in the meantime, although the key was used every minute until then' do
    serve(code: 200, body: JSON.generate(jwks_with_key))
    60.times do
      expect(outcome(verifier, token)).to eq('accepted')
      now[:seconds] += minute
    end
    Typhoeus::Expectation.clear
    serve(code: 200, body: JSON.generate({ keys: [] }))

    error = outcome(verifier, token)

    expect(error).to be_a(AuthressSdk::TokenVerifier::TokenVerificationError)
    expect(error.message).to start_with('Unauthorized: KID was not found in the list of valid JWKs')
  end

  it 'keeps accepting the token after the hour when the JWKS cannot be fetched' do
    serve(code: 200, body: JSON.generate(jwks_with_key))
    expect(outcome(verifier, token)).to eq('accepted')
    now[:seconds] += hour
    Typhoeus::Expectation.clear
    serve(code: 503, body: '{}')

    expect(outcome(verifier, token)).to eq('accepted')
  end

  it 'asks for the JWKS once a minute at most while the key does not exist, and then finds a key created in the meantime' do
    serve(code: 200, body: JSON.generate({ keys: [] }))
    expect(outcome(verifier, token).message).to start_with('Unauthorized: KID was not found')
    expect(outcome(verifier, token).message).to start_with('Unauthorized: KID was not found')
    expect(requests.length).to eq(1)

    Typhoeus::Expectation.clear
    serve(code: 200, body: JSON.generate(jwks_with_key))
    now[:seconds] += minute

    expect(outcome(verifier, token)).to eq('accepted')
    expect(requests.length).to eq(2)
  end

  it 'treats a JWKS that answers 404 as a key that does not exist and remembers it for a minute' do
    serve(code: 404, body: '{}')

    expect(outcome(verifier, token).message).to start_with('Unauthorized: KID was not found')
    expect(outcome(verifier, token).message).to start_with('Unauthorized: KID was not found')
    expect(requests.length).to eq(1)
  end

  it 'raises the failure when the JWKS cannot be fetched and nothing was cached' do
    serve(code: 503, body: '{}')

    expect(outcome(verifier, token).message).to start_with('Unauthorized: Failed to fetch jwks from')
  end
end
