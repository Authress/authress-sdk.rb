require 'spec_helper'
require 'json'

describe 'PQC phase 0 characterization of service client signing in the unmodified SDK' do
  fixtures = JSON.parse(File.read(File.join(__dir__, 'fixtures', 'pqc-fixtures.json')))
  fixture_client = fixtures['serviceClientAccessKey']
  fixed_now = Time.at(1767225600)

  # The fixture access key cannot be signed with today (see its own example), so the signing output is pinned with the
  # access key and public jwk that the existing service_client_token_provider_spec.rb already uses.
  signable_access_key = 'CLIENT.KEY.ACCOUNT.MC4CAQAwBQYDK2VwBCIEIDVjjrIVCH3dVRq4ixRzBwjVHSoB2QzZ2iJuHq1Wshwp'
  signable_public_jwk = { 'alg' => 'EdDSA', 'kty' => 'OKP', 'crv' => 'Ed25519', 'x' => 'JxtSC5tZZJuaW7Aeu5Kh_3tgCpPZRkHaaFyTj5sQ3KU' }

  def decode_segment(segment)
    JSON.parse(Base64.urlsafe_decode64(segment))
  end

  def error_of
    yield
    'no error'
  rescue Exception => e
    "#{e.class}: #{e.message.lines.first.strip}"
  end

  before do
    allow(Time).to receive(:now).and_return(fixed_now)
  end

  it '[will change in phase 1] cannot sign with the fixture access key because its raw key has base64 + and / characters that the SDK drops while re-encoding' do
    provider = AuthressSdk::ServiceClientTokenProvider.new(fixture_client['accessKey'], fixtures['customDomain'])
    expect(error_of { provider.get_token() }).to eq('ArgumentError: expected 32-byte String, got 31')
  end

  describe 'a token signed with an access key whose raw key survives the re-encoding' do
    token = nil

    before do
      token = AuthressSdk::ServiceClientTokenProvider.new(signable_access_key, fixtures['customDomain']).get_token()
    end

    it 'has exactly the EdDSA alg, the access key id as kid, and the at+jwt typ in the header' do
      expect(decode_segment(token.split('.')[0])).to eq({ 'alg' => 'EdDSA', 'kid' => 'KEY', 'typ' => 'at+jwt' })
    end

    it 'has the custom domain client issuer, the client as sub and client_id, and the account audience in the payload' do
      expect(decode_segment(token.split('.')[1])).to eq({
        'aud' => 'ACCOUNT.accounts.authress.io',
        'iss' => 'https://auth.example.com/v1/clients/CLIENT',
        'sub' => 'CLIENT',
        'client_id' => 'CLIENT',
        'iat' => 1767225600,
        'exp' => 1767225600 + 86400,
        'scope' => 'openid'
      })
    end

    it 'has a signature that verifies against the public jwk of the access key' do
      verify_key = JWT::JWK.new(signable_public_jwk).verify_key
      decoded_payload, decoded_header = JWT.decode(token, verify_key, true, { algorithm: 'EdDSA' })
      expect(decoded_payload['sub']).to eq('CLIENT')
      expect(decoded_header['kid']).to eq('KEY')
    end

    it 'has a signature that does not verify against a different key' do
      other_key = JWT::JWK.new(fixtures['jwks']['jwksAllWithAlg']['keys'][0]).verify_key
      expect { JWT.decode(token, other_key, true, { algorithm: 'EdDSA' }) }.to raise_error(JWT::VerificationError)
    end
  end

  it '[will change in phase 1] raises NoMethodError on the second get_token call because the cached Hash is read with .token' do
    provider = AuthressSdk::ServiceClientTokenProvider.new(signable_access_key, fixtures['customDomain'])
    provider.get_token()
    expect(error_of { provider.get_token() }).to eq("NoMethodError: undefined method `token' for an instance of Hash")
  end

  describe 'a malformed service client access key' do
    missing_exception_method = "NoMethodError: undefined method `Exception' for an instance of AuthressSdk::ServiceClientTokenProvider"
    {
      '[will change in phase 1] without the private key segment raises NoMethodError for the nonexistent Exception method' => ['sc_fixture.sc-ed-1.acc_fixture', missing_exception_method],
      '[will change in phase 1] that is an empty string raises NoMethodError for the nonexistent Exception method' => ['', missing_exception_method],
      'with a private key segment that is not a pkcs8 key raises the OpenSSL parse error' => ['sc_fixture.sc-ed-1.acc_fixture.bm90LWEta2V5', 'OpenSSL::PKey::PKeyError: Could not parse PKey']
    }.each do |label, (access_key, expected_error)|
      it label do
        expect(error_of { AuthressSdk::ServiceClientTokenProvider.new(access_key, fixtures['customDomain']).get_token() }).to eq(expected_error)
      end
    end
  end
end
