require 'spec_helper'
require 'json'

NIST_ML_DSA_KNOWN_ANSWER_TESTS = JSON.parse(File.read(File.join(__dir__, 'fixtures', 'nist-ml-dsa-known-answer-tests.json')))

# The token verifier turns the AKP JWK into a key with JWT::JWK.new(...).verify_key, so the known answer tests run through that key.
# A known answer test message is raw bytes, not a JWS signing input, so it cannot be passed through verify_token itself.
describe 'NIST official ML-DSA known answer tests through the token verifier JWK key' do
  it 'pins the NIST ACVP-Server commit the known answer tests come from' do
    expect(NIST_ML_DSA_KNOWN_ANSWER_TESTS['source']['commit']).to eq('c719d09ba78c58c8a2083f0967c23fafb2e088bc')
  end

  NIST_ML_DSA_KNOWN_ANSWER_TESTS['signatureVerification'].each do |known_answer|
    it "#{known_answer['vectorSet']} #{known_answer['parameterSet']} tcId #{known_answer['tcId']} (#{known_answer['reason']}) verifies #{known_answer['testPassed']}" do
      public_jwk = { 'kty' => 'AKP', 'alg' => known_answer['parameterSet'], 'pub' => Base64.urlsafe_encode64([known_answer['pk']].pack('H*'), padding: false) }
      verify_key = JWT::JWK.new(public_jwk).verify_key

      verified = begin
        verify_key.verify([known_answer['message']].pack('H*'), [known_answer['signature']].pack('H*'))
      rescue JWT::PQ::Error
        false
      end

      expect(verified).to eq(known_answer['testPassed'])
    end
  end
end
