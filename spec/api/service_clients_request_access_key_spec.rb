require 'spec_helper'
require 'json'

describe 'ServiceClientsApi#request_access_key' do
  let(:request_url) { 'https://authress.sdk.test/v1/clients/sc_fixture/access-keys' }
  let(:created_key_body) { '{"clientId":"sc_fixture","keyId":"abcd","algorithm":"EdDSA","accessKey":"x"}' }
  let(:captured_requests) { [] }
  let(:service_clients_api) do
    authress_client = AuthressSdk::AuthressClient.new
    authress_client.base_url = 'https://authress.sdk.test'
    AuthressSdk::ServiceClientsApi.new(authress_client)
  end

  before do
    Typhoeus::Config.block_connection = true
    requests = captured_requests
    body = created_key_body
    Typhoeus.stub(request_url).and_return do |request|
      requests << request
      Typhoeus::Response.new(code: 201, headers: { 'Content-Type' => 'application/json' }, body: body)
    end
  end

  after do
    Typhoeus::Expectation.clear
    Typhoeus::Config.block_connection = false
  end

  it 'posts the uploaded public key and algorithm as the json body' do
    client_access_key = AuthressSdk::ClientAccessKey.new(public_key: 'MCowBQYDK2VwAyEA', algorithm: 'RS512')

    service_clients_api.request_access_key('sc_fixture', client_access_key: client_access_key)

    expect(captured_requests.length).to eq(1)
    expect(captured_requests.first.options[:method]).to eq(:post)
    expect(captured_requests.first.options[:body]).to eq('{"publicKey":"MCowBQYDK2VwAyEA","algorithm":"RS512"}')
    expect(captured_requests.first.options[:headers]['Content-Type']).to eq('application/json')
  end

  it 'accepts the client access key as a hash' do
    service_clients_api.request_access_key('sc_fixture', client_access_key: { publicKey: 'MCowBQYDK2VwAyEA', algorithm: 'RS512' })

    expect(captured_requests.first.options[:body]).to eq('{"publicKey":"MCowBQYDK2VwAyEA","algorithm":"RS512"}')
  end

  it 'sends no body when no client access key is given' do
    service_clients_api.request_access_key('sc_fixture')

    expect(captured_requests.length).to eq(1)
    expect(captured_requests.first.options[:method]).to eq(:post)
    expect(captured_requests.first.options[:body]).to be_nil
    expect(captured_requests.first.options[:headers]['Content-Type']).to eq('application/json')
  end

  it 'returns the created access key with its algorithm' do
    created = service_clients_api.request_access_key('sc_fixture')

    expect(created.algorithm).to eq('EdDSA')
    expect(created.key_id).to eq('abcd')
    expect(created.client_id).to eq('sc_fixture')
  end
end
