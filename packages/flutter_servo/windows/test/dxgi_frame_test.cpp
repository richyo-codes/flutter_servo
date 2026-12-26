#include "../dxgi_frame.h"

#include <cassert>
#include <cstdint>

using Microsoft::WRL::ComPtr;

int main() {
  // WARP keeps this independent of the runner's physical display adapter.
  ComPtr<ID3D11Device> producer, consumer;
  ComPtr<ID3D11DeviceContext> context;
  assert(SUCCEEDED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, 0,
      nullptr, 0, D3D11_SDK_VERSION, &producer, nullptr, &context)));
  assert(SUCCEEDED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, 0,
      nullptr, 0, D3D11_SDK_VERSION, &consumer, nullptr, nullptr)));
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = desc.Height = 2;
  desc.ArraySize = desc.MipLevels = desc.SampleDesc.Count = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
  desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
  ComPtr<ID3D11Texture2D> source;
  assert(SUCCEEDED(producer->CreateTexture2D(&desc, nullptr, &source)));
  ComPtr<IDXGIKeyedMutex> mutex;
  ComPtr<IDXGIResource> resource;
  assert(SUCCEEDED(source.As(&mutex)));
  assert(SUCCEEDED(source.As(&resource)));
  HANDLE handle = nullptr;
  assert(SUCCEEDED(resource->GetSharedHandle(&handle)));
  assert(mutex->AcquireSync(0, 1000) == S_OK);
  const uint32_t corners[4] = {0xffff0000, 0xff00ff00, 0xff0000ff, 0xffffffff};
  context->UpdateSubresource(source.Get(), 0, nullptr, corners, 8, 0);
  context->Flush();
  assert(mutex->ReleaseSync(0) == S_OK);

  flutter_servo::DxgiFrame snapshot;
  assert(flutter_servo::InitializeDxgiBlit(consumer.Get()));
  assert(snapshot.Copy(consumer.Get(), handle, 2, 2));
  assert(snapshot.handle != handle);
  assert(mutex->AcquireSync(0, 1000) == S_OK);
  const uint32_t black[4] = {};
  context->UpdateSubresource(source.Get(), 0, nullptr, black, 8, 0);
  context->Flush();
  assert(mutex->ReleaseSync(0) == S_OK);

  // Reopen the presentation handle independently, as Flutter would.
  ComPtr<ID3D11Texture2D> imported, staging;
  assert(SUCCEEDED(producer->OpenSharedResource(
      snapshot.handle, IID_PPV_ARGS(imported.GetAddressOf()))));
  imported->GetDesc(&desc);
  assert(desc.MiscFlags == D3D11_RESOURCE_MISC_SHARED);
  desc.MiscFlags = desc.BindFlags = 0;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  assert(SUCCEEDED(producer->CreateTexture2D(&desc, nullptr, &staging)));
  context->CopyResource(staging.Get(), imported.Get());
  D3D11_MAPPED_SUBRESOURCE mapped{};
  assert(SUCCEEDED(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped)));
  const auto* top = static_cast<const uint32_t*>(mapped.pData);
  const auto* bottom = top + mapped.RowPitch / sizeof(uint32_t);
  assert(top[0] == corners[2] && top[1] == corners[3]);
  assert(bottom[0] == corners[0] && bottom[1] == corners[1]);
  context->Unmap(staging.Get(), 0);
  std::puts("PASS: keyed DXGI handoff, producer reuse and independent pixels");
}
