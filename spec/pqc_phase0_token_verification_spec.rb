require 'spec_helper'
require 'digest'
require 'json'

PQC_FIXTURES = JSON.parse(File.read(File.join(__dir__, 'fixtures', 'pqc-fixtures.json')))

PQC_MISMATCHED_ALGORITHM = 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Token is invalid - Expected a different algorithm'.freeze
PQC_ACCEPTED_USER = 'accepted sub=user_fixture'.freeze

def pqc_unsupported(algorithm, key_type)
  "rejected AuthressSdk::TokenVerifier::UnsupportedAlgorithmError: Unauthorized: Unsupported algorithm '#{algorithm || '(none)'}' for key type '#{key_type}'"
end

def pqc_outcome_of_verification(variant_name, token)
  jwks_body = JSON.generate(PQC_FIXTURES['jwks'].fetch(variant_name))
  PQC_FIXTURES['jwksUrls'].each_value do |url|
    Typhoeus.stub(url).and_return(Typhoeus::Response.new(code: 200, body: jwks_body))
  end

  verifier = AuthressSdk::TokenVerifier.new()
  begin
    claims = verifier.verify_token(PQC_FIXTURES['customDomain'], token)
    "accepted sub=#{claims['sub']}"
  rescue StandardError => e
    "rejected #{e.class}: #{e.message}"
  end
end

def pqc_outcome_of_jwk_set(variant_name)
  keys = JWT::JWK::Set.new(PQC_FIXTURES['jwks'].fetch(variant_name))
  described_keys = keys.map { |key| "#{key[:kid]}=#{key.class}" }
  described_keys.empty? ? 'no keys' : described_keys.join(',')
rescue StandardError => e
  "raised #{e.class}: #{e.message}"
end

def pqc_description(name, defects)
  defects.include?(name) ? "[will change in phase 1] #{name}" : name
end

describe 'PQC phase 0 characterization of token verification in the unmodified SDK' do
  before do
    Typhoeus::Config.block_connection = true
  end

  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  describe 'fixture guards' do
    it 'fails if the shared fixture file is edited' do
      expect(Digest::SHA256.file(File.join(__dir__, 'fixtures', 'pqc-fixtures.json')).hexdigest).to eq('9a64c40c15ffda631d8ff4c4079436f7882ccea06c94ad467a64db26a274c8c1')
    end

    it 'fails if any phase 0 fixture token changes when later phases extend the fixture file' do
      all_tokens = PQC_FIXTURES['tokens'].merge(PQC_FIXTURES['serviceClientTokens'].transform_keys { |name| "serviceClient.#{name}" })
      token_digests = all_tokens.transform_values { |entry| Digest::SHA256.hexdigest(entry['token'])[0, 16] }
      phase0_token_digests = {
        'algNoneUnsigned' => '1acc92a03fad2afd',
        'expired' => 'a77db59bb09edcf0',
        'headerAlgDiffersFromJwkAlg' => '47f21e4b174c12bb',
        'headerAlgRS256ForRS512Key' => '48b522dfe564e216',
        'serviceClient.subDoesNotMatchIssuerClientId' => '638e80550d4f5394',
        'serviceClient.validEdDSA' => '944c5650e47c5b3e',
        'tamperedPayload' => '611e5e63c5e0e0ac',
        'tamperedSignature' => '8c1c364adf7d8b9e',
        'unknownKid' => '90a219316393196d',
        'validES256' => 'c11478420a2c7a81',
        'validEdDSA' => '5d67055cdc9ce29f',
        'validEdDSAWhenJwkHasNoAlg' => '5d67055cdc9ce29f',
        'validEdDSAWithAkpKeyInJwks' => '5d67055cdc9ce29f',
        'validEdDSAWithNonStringJwkMembers' => '5d67055cdc9ce29f',
        'validEdDSAWithUnknownKeyTypeInJwks' => '5d67055cdc9ce29f',
        'validMlDsa44' => '378b0a22c7e3bddb',
        'validRS256With2048BitKey' => 'cc458a15cf023196',
        'validRS512WhenJwkHasNoAlg' => 'c6ac34645784a187',
        'validRS512With2048BitKey' => 'c6ac34645784a187',
        'validRS512With4096BitKey' => '5d62d7a6fe87174b',
        'wrongIssuer' => 'e6ebcda34bb1690e'
      }
      expect(token_digests.slice(*phase0_token_digests.keys)).to eq(phase0_token_digests)
    end
  end

  describe 'account tokens through TokenVerifier#verify_token with the named jwks served over stubbed http' do
    expected_outcomes = {
      'validEdDSA' => PQC_ACCEPTED_USER,
      'validRS512With2048BitKey' => pqc_unsupported('RS512', 'RSA'),
      'validRS512With4096BitKey' => pqc_unsupported('RS512', 'RSA'),
      'validRS256With2048BitKey' => pqc_unsupported('RS256', 'RSA'),
      'validES256' => pqc_unsupported('ES256', 'EC'),
      'validMlDsa44' => pqc_unsupported('ML-DSA-44', 'AKP'),
      'validEdDSAWhenJwkHasNoAlg' => PQC_ACCEPTED_USER,
      'validRS512WhenJwkHasNoAlg' => pqc_unsupported('RS512', 'RSA'),
      'validEdDSAWithAkpKeyInJwks' => PQC_ACCEPTED_USER,
      'validEdDSAWithUnknownKeyTypeInJwks' => PQC_ACCEPTED_USER,
      'validEdDSAWithNonStringJwkMembers' => PQC_ACCEPTED_USER,
      'tamperedSignature' => 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Token is invalid - Signature verification failed',
      'tamperedPayload' => 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Token is invalid - Signature verification failed',
      'unknownKid' => 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: KID was not found in the list of valid JWKs: kid-that-does-not-exist',
      'expired' => 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Token is invalid - Signature has expired',
      'wrongIssuer' => 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Issuer does not match',
      'headerAlgDiffersFromJwkAlg' => PQC_MISMATCHED_ALGORITHM,
      'headerAlgRS256ForRS512Key' => pqc_unsupported('RS512', 'RSA'),
      'algNoneUnsigned' => PQC_MISMATCHED_ALGORITHM,
      'validES384' => PQC_ACCEPTED_USER,
      'validES512' => PQC_ACCEPTED_USER,
      'validES384WhenJwkHasNoAlg' => PQC_ACCEPTED_USER,
      'validES512WhenJwkHasNoAlg' => PQC_ACCEPTED_USER,
      'validMlDsa65' => pqc_unsupported('ML-DSA-65', 'AKP'),
      'validMlDsa87' => pqc_unsupported('ML-DSA-87', 'AKP'),
      'validRS512With1024BitKey' => pqc_unsupported('RS512', 'RSA'),
      'validRS512With3072BitKey' => pqc_unsupported('RS512', 'RSA'),
      'validRS512With8192BitKey' => pqc_unsupported('RS512', 'RSA'),
      'validRS512With8200BitKey' => pqc_unsupported('RS512', 'RSA'),
      'validRS256With3072BitKey' => pqc_unsupported('RS256', 'RSA')
    }

    defects = %w[
      validRS512With2048BitKey validRS512With4096BitKey validRS256With2048BitKey validMlDsa44
      validRS512WhenJwkHasNoAlg headerAlgRS256ForRS512Key
      validMlDsa65 validMlDsa87
      validRS512With3072BitKey validRS512With8192BitKey validRS256With3072BitKey
    ]

    PQC_FIXTURES['tokens'].each do |name, entry|
      it pqc_description(name, defects) do
        expect(pqc_outcome_of_verification(entry['jwks'], entry['token'])).to eq(expected_outcomes.fetch(name))
      end
    end

    it 'has an expected outcome for every fixture token' do
      expect(expected_outcomes.keys).to match_array(PQC_FIXTURES['tokens'].keys)
    end
  end

  describe 'service client tokens through TokenVerifier#verify_token with the named jwks served over stubbed http' do
    expected_outcomes = {
      'validEdDSA' => 'accepted sub=sc_fixture',
      'subDoesNotMatchIssuerClientId' => 'rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: Service ID does not match token sub claim'
    }

    PQC_FIXTURES['serviceClientTokens'].each do |name, entry|
      it name do
        expect(pqc_outcome_of_verification(entry['jwks'], entry['token'])).to eq(expected_outcomes.fetch(name))
      end
    end

    it 'has an expected outcome for every fixture service client token' do
      expect(expected_outcomes.keys).to match_array(PQC_FIXTURES['serviceClientTokens'].keys)
    end
  end

  describe 'JWT::JWK::Set parsing of each jwks variant' do
    all_standard_keys = 'ed-1=JWT::EdDSA::JWK::OKP,rs512-2048=JWT::JWK::RSA,rs512-4096=JWT::JWK::RSA,rs256-2048=JWT::JWK::RSA,es256-1=JWT::JWK::EC'

    expected_outcomes = {
      'jwksAllWithAlg' => all_standard_keys,
      'jwksWithoutAlg' => all_standard_keys,
      'jwksWithMlDsa44' => 'no keys',
      'jwksWithMlDsa44AndEdDSA' => all_standard_keys,
      'jwksWithUnknownKeyType' => all_standard_keys,
      'jwksWithNonStringMembers' => all_standard_keys,
      'serviceClientJwks' => 'sc-ed-1=JWT::EdDSA::JWK::OKP',
      'jwksEcWithAlg' => 'es384-1=JWT::JWK::EC,es512-1=JWT::JWK::EC',
      'jwksEcWithoutAlg' => 'es384-1=JWT::JWK::EC,es512-1=JWT::JWK::EC',
      'jwksWithMlDsa65' => 'no keys',
      'jwksWithMlDsa87' => 'no keys',
      'jwksRsaKeySizes' => 'rs512-1024=JWT::JWK::RSA,rs512-3072=JWT::JWK::RSA,rs512-8192=JWT::JWK::RSA,rs512-8200=JWT::JWK::RSA,rs256-3072=JWT::JWK::RSA'
    }

    it 'has an expected outcome for every jwks variant' do
      expect(expected_outcomes.keys).to match_array(PQC_FIXTURES['jwks'].keys)
    end

    PQC_FIXTURES['jwks'].each_key do |variant_name|
      it pqc_description(variant_name, %w[jwksWithMlDsa44 jwksWithMlDsa44AndEdDSA jwksWithMlDsa65 jwksWithMlDsa87]) do
        expect(pqc_outcome_of_jwk_set(variant_name)).to eq(expected_outcomes.fetch(variant_name))
      end
    end
  end
end

describe 'TokenVerifier JWKS entries other than the kid match' do
  eddsa_jwk = PQC_FIXTURES['jwks']['jwksAllWithAlg']['keys'].find { |key| key['kid'] == 'ed-1' }

  def outcome_with_jwks_body(body)
    PQC_FIXTURES['jwksUrls'].each_value do |url|
      Typhoeus.stub(url).and_return(Typhoeus::Response.new(code: 200, body: body))
    end
    claims = AuthressSdk::TokenVerifier.new().verify_token(PQC_FIXTURES['customDomain'], PQC_FIXTURES['tokens']['validEdDSA']['token'])
    "accepted sub=#{claims['sub']}"
  rescue StandardError => e
    "rejected #{e.class}: #{e.message}"
  end

  before { Typhoeus::Config.block_connection = true }
  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  it 'ignores entries that are null, not objects, or have a non string kid' do
    body = JSON.generate({ keys: [nil, 'not-a-key', { kid: ['ed-1'], kty: 'OKP' }, eddsa_jwk] })
    expect(outcome_with_jwks_body(body)).to eq(PQC_ACCEPTED_USER)
  end

  it 'rejects a matching key whose declared alg does not fit its key type as unsupported' do
    expect(outcome_with_jwks_body(JSON.generate({ keys: [eddsa_jwk.merge('alg' => 'RS512')] }))).to eq(pqc_unsupported('RS512', 'OKP'))
  end

  it 'rejects a matching key with an unknown key type and no alg as unsupported' do
    expect(outcome_with_jwks_body(JSON.generate({ keys: [{ kid: 'ed-1', kty: 'XYZ' }] }))).to eq(pqc_unsupported(nil, 'XYZ'))
  end

  it 'treats a JWKS response without a keys array as the key not being found' do
    expect(outcome_with_jwks_body(JSON.generate({ keys: 'nope' }))).to eq('rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: KID was not found in the list of valid JWKs: ed-1')
  end

  it 'rejects a JWKS body that is not JSON as unauthorized' do
    expect(outcome_with_jwks_body('<html>')).to eq('rejected AuthressSdk::TokenVerifier::TokenVerificationError: Unauthorized: The JWKS could not be read')
  end

  it 'rejects an EC key whose declared alg does not match its curve as unsupported' do
    es384_jwk = PQC_FIXTURES['jwks']['jwksEcWithAlg']['keys'].find { |key| key['kid'] == 'es384-1' }
    PQC_FIXTURES['jwksUrls'].each_value do |url|
      Typhoeus.stub(url).and_return(Typhoeus::Response.new(code: 200, body: JSON.generate({ keys: [es384_jwk.merge('alg' => 'ES512')] })))
    end
    expect { AuthressSdk::TokenVerifier.new().verify_token(PQC_FIXTURES['customDomain'], PQC_FIXTURES['tokens']['validES384']['token']) }
      .to raise_error(AuthressSdk::TokenVerifier::UnsupportedAlgorithmError, "Unauthorized: Unsupported algorithm 'ES512' for key type 'EC'")
  end

  it 'rejects a P-256 key without an alg as unsupported because P-256 has no default' do
    es256_jwk = PQC_FIXTURES['jwks']['jwksAllWithAlg']['keys'].find { |key| key['kid'] == 'es256-1' }.reject { |name, _| name == 'alg' }
    PQC_FIXTURES['jwksUrls'].each_value do |url|
      Typhoeus.stub(url).and_return(Typhoeus::Response.new(code: 200, body: JSON.generate({ keys: [es256_jwk] })))
    end
    expect { AuthressSdk::TokenVerifier.new().verify_token(PQC_FIXTURES['customDomain'], PQC_FIXTURES['tokens']['validES256']['token']) }
      .to raise_error(AuthressSdk::TokenVerifier::UnsupportedAlgorithmError) { |error| expect(error.algorithm).to be_nil }
  end

  it 'exposes the resolved algorithm on the unsupported algorithm error' do
    PQC_FIXTURES['jwksUrls'].each_value do |url|
      Typhoeus.stub(url).and_return(Typhoeus::Response.new(code: 200, body: JSON.generate(PQC_FIXTURES['jwks']['jwksAllWithAlg'])))
    end
    expect { AuthressSdk::TokenVerifier.new().verify_token(PQC_FIXTURES['customDomain'], PQC_FIXTURES['tokens']['validES256']['token']) }
      .to raise_error(AuthressSdk::TokenVerifier::UnsupportedAlgorithmError) { |error| expect(error.algorithm).to eq('ES256') }
  end
end
