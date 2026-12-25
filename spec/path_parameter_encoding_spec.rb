require 'spec_helper'

describe 'path parameter encoding' do
  let(:api) { AuthressSdk::UserPermissionsApi.new }
  let(:requested_paths) { [] }

  before do
    paths = requested_paths
    allow_any_instance_of(AuthressSdk::AuthressClient).to receive(:call_api) do |_client, _method, path, _opts|
      paths << path
      [nil, 200, {}]
    end
  end

  it 'encodes a resource uri that tries to traverse out of its path segment' do
    api.authorize_user('mallory', 'resources/1/../2', 'READ')
    expect(requested_paths.last).to eq('/v1/users/mallory/resources/resources%2F1%2F..%2F2/permissions/READ')
  end

  it 'encodes a resource uri that tries to end the path with a query string' do
    api.authorize_user('eve', 'resources/1/../../../resources?', 'READ')
    expect(requested_paths.last).to eq('/v1/users/eve/resources/resources%2F1%2F..%2F..%2F..%2Fresources%3F/permissions/READ')
  end

  it 'encodes a resource uri that smuggles a different permission' do
    api.authorize_user('bob', 'resources/1/permissions/READ?', 'DELETE')
    expect(requested_paths.last).to eq('/v1/users/bob/resources/resources%2F1%2Fpermissions%2FREAD%3F/permissions/DELETE')
  end

  it 'encodes the user id and the permission' do
    api.authorize_user('a/b?c', 'resources/1', 'x/y')
    expect(requested_paths.last).to eq('/v1/users/a%2Fb%3Fc/resources/resources%2F1/permissions/x%2Fy')
  end
end
