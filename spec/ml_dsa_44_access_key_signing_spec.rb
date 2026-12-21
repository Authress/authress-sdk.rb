require 'spec_helper'
require 'json'
require 'jwt/pq'

describe 'AuthressSdk::ServiceClientTokenProvider ML-DSA-44 access keys' do
  ml_dsa_44_key_generation_cases = JSON.parse(File.read(File.join(__dir__, 'fixtures', 'nist-ml-dsa-known-answer-tests.json')))['keyGeneration'].select { |c| c['parameterSet'] == 'ML-DSA-44' }
  key_id = 'sc-mldsa44-1'
  # NIST keyGen tcId 2 is used because its seed in standard base64 has both a + and a /, so the two encodings differ
  nist_case = ml_dsa_44_key_generation_cases.find { |c| c['tcId'] == 2 }
  standard_base64_seed = Base64.strict_encode64([nist_case['seed']].pack('H*'))
  base64_url_seed = Base64.urlsafe_encode64([nist_case['seed']].pack('H*'), padding: false)

  def access_key_for(key_id, private_key_segment)
    "sc_fixture.#{key_id}.acc_fixture.#{private_key_segment}"
  end

  def verify(token, key_generation_case)
    public_key = JWT::PQ::Key.from_public_key(:ml_dsa_44, [key_generation_case['pk']].pack('H*'))
    JWT.decode(token, public_key, true, { algorithm: 'ML-DSA-44' })
  end

  it 'uses a NIST seed whose standard base64 has a + and a / and whose base64url form is 43 characters' do
    expect(standard_base64_seed).to include('+').and include('/')
    expect(base64_url_seed.length).to eq(43)
  end

  {
    'base64url, as the server issues it' => base64_url_seed,
    'standard base64 with padding' => standard_base64_seed
  }.each do |encoding, encoded_seed|
    it "signs an ML-DSA-44 at+jwt that verifies against the NIST public key from a #{encoding} seed" do
      token = AuthressSdk::ServiceClientTokenProvider.new(access_key_for(key_id, "mldsa44-#{encoded_seed}"), 'auth.example.com').get_token()

      payload, header = verify(token, nist_case)
      expect(header).to eq({ 'typ' => 'at+jwt', 'alg' => 'ML-DSA-44', 'kid' => key_id })
      expect(payload).to include('sub' => 'sc_fixture', 'client_id' => 'sc_fixture', 'aud' => 'acc_fixture.accounts.authress.io')
    end
  end

  it 'signs a token that verifies against the NIST public key for every NIST ML-DSA-44 key generation seed' do
    expect(ml_dsa_44_key_generation_cases.length).to eq(25)
    ml_dsa_44_key_generation_cases.each do |key_generation_case|
      seed = Base64.urlsafe_encode64([key_generation_case['seed']].pack('H*'), padding: false)
      token = AuthressSdk::ServiceClientTokenProvider.new(access_key_for(key_id, "mldsa44-#{seed}"), 'auth.example.com').get_token()

      expect(verify(token, key_generation_case)[1]['alg']).to eq('ML-DSA-44'), "tcId #{key_generation_case['tcId']}"
    end
  end

  [31, 33, 0].each do |seed_length|
    it "raises ArgumentError from get_token when the ML-DSA-44 seed is #{seed_length} bytes instead of 32" do
      seed = Base64.urlsafe_encode64("\0" * seed_length, padding: false)
      provider = AuthressSdk::ServiceClientTokenProvider.new(access_key_for(key_id, "mldsa44-#{seed}"), 'auth.example.com')

      expect { provider.get_token() }.to raise_error(ArgumentError)
    end
  end
end
