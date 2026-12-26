#pragma once

#include <d3d11.h>
#include <d3dcompiler.h>
#include <wrl/client.h>

#include <cstdio>

namespace flutter_servo {

// Configure the dedicated copy device once. Its immediate context retains
// the shaders. ANGLE exposes GL's bottom row first; Flutter expects top first.
inline bool InitializeDxgiBlit(ID3D11Device* device) {
  using Microsoft::WRL::ComPtr;
  static constexpr char shader[] = R"(
    float4 vs(uint id : SV_VertexID) : SV_Position {
      return float4(id == 1 ? 3 : -1, id == 2 ? -3 : 1, 0, 1);
    }
    Texture2D<float4> frame : register(t0);
    float4 ps(float4 pos : SV_Position) : SV_Target {
      uint width, height;
      frame.GetDimensions(width, height);
      return frame.Load(int3(int(pos.x), int(height) - 1 - int(pos.y), 0));
    }
  )";
  ComPtr<ID3DBlob> vs, ps;
  ComPtr<ID3D11VertexShader> vertex;
  ComPtr<ID3D11PixelShader> pixel;
  if (FAILED(D3DCompile(shader, sizeof(shader) - 1, nullptr, nullptr, nullptr,
                        "vs", "vs_4_0", 0, 0, &vs, nullptr)) ||
      FAILED(D3DCompile(shader, sizeof(shader) - 1, nullptr, nullptr, nullptr,
                        "ps", "ps_4_0", 0, 0, &ps, nullptr)) ||
      FAILED(device->CreateVertexShader(vs->GetBufferPointer(),
                                        vs->GetBufferSize(), nullptr, &vertex)) ||
      FAILED(device->CreatePixelShader(ps->GetBufferPointer(),
                                       ps->GetBufferSize(), nullptr, &pixel)))
    return false;
  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  context->VSSetShader(vertex.Get(), nullptr, 0);
  context->PSSetShader(pixel.Get(), nullptr, 0);
  return true;
}

// One immutable destination per publication. Neither a subsequent Servo paint
// nor a delayed Flutter import can overwrite a frame still in use.
struct DxgiFrame {
  Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
  HANDLE handle = nullptr;
  UINT width = 0;
  UINT height = 0;

  bool Copy(ID3D11Device* device, HANDLE source_handle, UINT w, UINT h) {
    using Microsoft::WRL::ComPtr;
    ComPtr<ID3D11Texture2D> source;
    if (!source_handle || FAILED(device->OpenSharedResource(
                              source_handle, IID_PPV_ARGS(source.GetAddressOf()))))
      return false;
    D3D11_TEXTURE2D_DESC desc{};
    source->GetDesc(&desc);
    if (desc.Width != w || desc.Height != h || desc.MipLevels != 1 ||
        desc.ArraySize != 1 || desc.SampleDesc.Count != 1 ||
        desc.Format != DXGI_FORMAT_B8G8R8A8_UNORM)
      return false;

    const bool keyed = (desc.MiscFlags & D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX) != 0;
    desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.CPUAccessFlags = 0;
    if (FAILED(device->CreateTexture2D(&desc, nullptr, texture.GetAddressOf())))
      return false;
    ComPtr<IDXGIResource> resource;
    if (FAILED(texture.As(&resource)) || FAILED(resource->GetSharedHandle(&handle)) ||
        !handle)
      return false;

    ComPtr<ID3D11DeviceContext> context;
    device->GetImmediateContext(context.GetAddressOf());
    ComPtr<ID3D11ShaderResourceView> input;
    ComPtr<ID3D11RenderTargetView> output;
    if (FAILED(device->CreateShaderResourceView(source.Get(), nullptr, &input)) ||
        FAILED(device->CreateRenderTargetView(texture.Get(), nullptr, &output)))
      return false;
    D3D11_QUERY_DESC query_desc{D3D11_QUERY_EVENT, 0};
    ComPtr<ID3D11Query> done;
    if (FAILED(device->CreateQuery(&query_desc, done.GetAddressOf())))
      return false;
    ComPtr<IDXGIKeyedMutex> mutex;
    if (keyed && (FAILED(source.As(&mutex)) || mutex->AcquireSync(0, 16) != S_OK)) {
      std::fputs("flutter_servo: DXGI source acquire failed\n", stderr);
      return false;
    }
    const D3D11_VIEWPORT viewport{0, 0, static_cast<float>(w),
                                  static_cast<float>(h), 0, 1};
    context->RSSetViewports(1, &viewport);
    context->OMSetRenderTargets(1, output.GetAddressOf(), nullptr);
    context->PSSetShaderResources(0, 1, input.GetAddressOf());
    context->Draw(3, 0);
    ID3D11ShaderResourceView* unbound = nullptr;
    context->PSSetShaderResources(0, 1, &unbound);
    context->OMSetRenderTargets(0, nullptr, nullptr);
    context->End(done.Get());
    context->Flush();
    const HRESULT released = keyed ? mutex->ReleaseSync(0) : S_OK;
    // Flutter imports on a different device without consuming our fence.
    // Do not return a partially written texture or spin forever on device loss.
    const auto start = GetTickCount64();
    HRESULT status;
    while ((status = context->GetData(done.Get(), nullptr, 0,
                                      D3D11_ASYNC_GETDATA_DONOTFLUSH)) == S_FALSE) {
      if (GetTickCount64() - start >= 50) return false;
      SwitchToThread();
    }
    if (released != S_OK || status != S_OK) return false;
    width = w;
    height = h;
    return true;
  }
};
}  // namespace flutter_servo
