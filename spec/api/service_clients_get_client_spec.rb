require 'spec_helper'

describe 'ServiceClientsApi#get_client' do
  let(:request_url) { 'https://authress.sdk.test/v1/clients/sc_fixture' }
  let(:client_body) do
    '{"clientId":"sc_fixture","createdTime":"2024-01-15T12:00:00.000Z","verificationKeys":[' \
    '{"keyId":"abcd","clientId":"sc_fixture","publicKey":"MCowBQYDK2VwAyEA","algorithm":"EdDSA","generationDate":"2024-01-15T12:00:00.000Z"},' \
    '{"keyId":"efgh","algorithm":"RS512"}]}'
  end
  let(:captured_requests) { [] }
  let(:service_clients_api) do
    authress_client = AuthressSdk::AuthressClient.new
    authress_client.base_url = 'https://authress.sdk.test'
    AuthressSdk::ServiceClientsApi.new(authress_client)
  end

  before do
    Typhoeus::Config.block_connection = true
    requests = captured_requests
    body = client_body
    Typhoeus.stub(request_url).and_return do |request|
      requests << request
      Typhoeus::Response.new(code: 200, headers: { 'Content-Type' => 'application/links+json' }, body: body)
    end
  end

  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  it 'exposes the algorithm of each verification key' do
    client = service_clients_api.get_client('sc_fixture')

    expect(captured_requests.length).to eq(1)
    expect(captured_requests.first.options[:method]).to eq(:get)
    expect(captured_requests.first.base_url).to eq(request_url)
    expect(client.verification_keys.length).to eq(2)
    expect(client.verification_keys[0].key_id).to eq('abcd')
    expect(client.verification_keys[0].algorithm).to eq('EdDSA')
    expect(client.verification_keys[0].public_key).to eq('MCowBQYDK2VwAyEA')
    expect(client.verification_keys[1].key_id).to eq('efgh')
    expect(client.verification_keys[1].algorithm).to eq('RS512')
  end
end
