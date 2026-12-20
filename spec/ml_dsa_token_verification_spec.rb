require 'spec_helper'
require 'json'

ML_DSA_FIXTURES = JSON.parse(File.read(File.join(__dir__, 'fixtures', 'pqc-fixtures.json')))

describe 'TokenVerifier ML-DSA verification' do
  before do
    Typhoeus::Config.block_connection = true
  end

  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  def outcome_with_jwks(jwks, token)
    ML_DSA_FIXTURES['jwksUrls'].each_value do |url|
      Typhoeus.stub(url).and_return(Typhoeus::Response.new(code: 200, body: JSON.generate(jwks)))
    end
    claims = AuthressSdk::TokenVerifier.new().verify_token(ML_DSA_FIXTURES['customDomain'], token)
    "accepted sub=#{claims['sub']}"
  rescue StandardError => e
    "rejected #{e.class}: #{e.message}"
  end

  def tampered_signature(token)
    header, payload, signature = token.split('.')
    "#{header}.#{payload}.#{signature[0] == 'A' ? 'B' : 'A'}#{signature[1..]}"
  end

  { 'ML-DSA-44' => %w[validMlDsa44 jwksWithMlDsa44], 'ML-DSA-65' => %w[validMlDsa65 jwksWithMlDsa65], 'ML-DSA-87' => %w[validMlDsa87 jwksWithMlDsa87] }.each do |algorithm, (token_name, jwks_name)|
    describe algorithm do
      let(:token) { ML_DSA_FIXTURES['tokens'][token_name]['token'] }
      let(:jwks) { ML_DSA_FIXTURES['jwks'][jwks_name] }

      it 'accepts a valid token signed by the AKP key' do
        expect(outcome_with_jwks(jwks, token)).to eq('accepted sub=user_fixture')
      end

      it 'rejects the token when its signature is changed' do
        expect(outcome_with_jwks(jwks, tampered_signature(token))).to start_with('rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Token is invalid')
      end

      it 'rejects the token when the AKP key has no alg, the token header never chooses the parameter set' do
        jwks_without_alg = { 'keys' => jwks['keys'].map { |key| key.reject { |member, _| member == 'alg' } } }

        expect(outcome_with_jwks(jwks_without_alg, token)).to eq("rejected AuthressSdk::TokenVerifier::UnsupportedAlgorithmError: Unauthorized: Unsupported algorithm '(none)' for key type 'AKP'")
      end
    end
  end

  it 'rejects an ML-DSA-65 token when the key with its kid is published as ML-DSA-44' do
    ml_dsa_44_key = ML_DSA_FIXTURES['jwks']['jwksWithMlDsa44']['keys'][0]
    ml_dsa_65_key = ML_DSA_FIXTURES['jwks']['jwksWithMlDsa65']['keys'][0]
    jwks = { 'keys' => [ml_dsa_65_key.merge('alg' => 'ML-DSA-44', 'pub' => ml_dsa_44_key['pub'])] }

    expect(outcome_with_jwks(jwks, ML_DSA_FIXTURES['tokens']['validMlDsa65']['token'])).to start_with('rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Token is invalid')
  end
end
