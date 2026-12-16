require 'spec_helper'
require 'json'

describe 'PQC phase 0 characterization of service client signing in the unmodified SDK' do
  fixtures = JSON.parse(File.read(File.join(__dir__, 'fixtures', 'pqc-fixtures.json')))
  fixture_client = fixtures['serviceClientAccessKey']
  fixed_now = Time.at(1767225600)

  # The access key and public jwk that the existing service_client_token_provider_spec.rb already uses.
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

  describe 'the fixture access key, whose seed re-encodes with base64 + and / characters' do
    client_id, key_id, account_id, key_segment = fixture_client['accessKey'].split('.', 4)
    pkcs8_der = Base64.strict_decode64(key_segment)

    it 'has a key segment containing a character that differs between the base64 alphabets' do
      expect(key_segment).to include('+')
    end

    {
      'standard base64 with padding, as the server issues it' => Base64.strict_encode64(pkcs8_der),
      'standard base64 without padding' => Base64.strict_encode64(pkcs8_der).delete('='),
      'base64url with padding' => Base64.urlsafe_encode64(pkcs8_der),
      'base64url without padding' => Base64.urlsafe_encode64(pkcs8_der, padding: false)
    }.each do |encoding, encoded_key|
      it "signs a token the fixture public jwk verifies when the key segment is #{encoding}" do
        access_key = [client_id, key_id, account_id, encoded_key].join('.')
        token = AuthressSdk::ServiceClientTokenProvider.new(access_key, fixtures['customDomain']).get_token()
        decoded_payload, decoded_header = JWT.decode(token, JWT::JWK.new(fixture_client['publicJwk']).verify_key, true, { algorithm: 'EdDSA' })
        expect(decoded_payload['sub']).to eq(fixture_client['clientId'])
        expect(decoded_header['kid']).to eq(fixture_client['keyId'])
      end
    end
  end

  it 'with a private key segment that contains characters outside both base64 alphabets raises ArgumentError' do
    expect(error_of { AuthressSdk::ServiceClientTokenProvider.new('sc_fixture.sc-ed-1.acc_fixture.not!base64', fixtures['customDomain']).get_token() }).to eq('ArgumentError: invalid base64')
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

  describe 'token caching' do
    it 'returns the cached token while it is more than an hour from expiry' do
      provider = AuthressSdk::ServiceClientTokenProvider.new(signable_access_key, fixtures['customDomain'])
      first = provider.get_token()
      allow(Time).to receive(:now).and_return(fixed_now + 23 * 3600 - 1)
      expect(provider.get_token()).to eq(first)
    end

    it 'signs a new token once the cached one is within an hour of expiry' do
      provider = AuthressSdk::ServiceClientTokenProvider.new(signable_access_key, fixtures['customDomain'])
      first = provider.get_token()
      allow(Time).to receive(:now).and_return(fixed_now + 23 * 3600)
      regenerated = provider.get_token()
      expect(regenerated).not_to eq(first)
      expect(decode_segment(regenerated.split('.')[1])['iat']).to eq(fixed_now.to_i + 23 * 3600)
    end
  end

  describe 'a malformed service client access key' do
    {
      'without the private key segment' => 'sc_fixture.sc-ed-1.acc_fixture',
      'that is an empty string' => '',
      'that is nil' => nil,
      'with an empty private key segment' => 'sc_fixture.sc-ed-1.acc_fixture.',
      'with a fifth segment' => 'sc_fixture.sc-ed-1.acc_fixture.key.extra'
    }.each do |label, access_key|
      it "#{label} raises ArgumentError naming the expected format" do
        expect { AuthressSdk::ServiceClientTokenProvider.new(access_key, fixtures['customDomain']).get_token() }
          .to raise_error(ArgumentError, 'Invalid Service Client Access Key, expected the format clientId.keyId.accountId.privateKey')
      end
    end

    it 'with a private key segment that is not a pkcs8 key raises the OpenSSL parse error' do
      expect(error_of { AuthressSdk::ServiceClientTokenProvider.new('sc_fixture.sc-ed-1.acc_fixture.bm90LWEta2V5', fixtures['customDomain']).get_token() }).to eq('OpenSSL::PKey::PKeyError: Could not parse PKey')
    end
  end
end
