// Direct3D 11 probe: creates a device, draws offscreen with real shaders, reads pixels back,
// and reports which graphics layer answered. Exit code 0 only when the pixels are right.
#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <stdio.h>
#include <string.h>

typedef HRESULT (WINAPI *D3DCompileFn)(LPCVOID, SIZE_T, LPCSTR, const void *, void *, LPCSTR, LPCSTR,
                                       UINT, UINT, ID3DBlob **, ID3DBlob **);

static const char *VS =
    "float4 main(uint id : SV_VertexID) : SV_Position {"
    "  float2 p = float2((id << 1) & 2, id & 2);"
    "  return float4(p * float2(2, -2) + float2(-1, 1), 0, 1); }";
static const char *PS = "float4 main() : SV_Target { return float4(1.0, 0.0, 0.0, 1.0); }";

static void module_path(const char *name) {
    char path[MAX_PATH] = "";
    HMODULE m = GetModuleHandleA(name);
    if (m && GetModuleFileNameA(m, path, sizeof path)) printf("module %s = %s\n", name, path);
    else printf("module %s = (not loaded)\n", name);
}

#define CHECK(hr, what) do { if (FAILED(hr)) { printf("FAIL %s hr=0x%08lx\n", what, (unsigned long)(hr)); return 2; } } while (0)

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    ID3D11Device *dev = NULL; ID3D11DeviceContext *ctx = NULL; D3D_FEATURE_LEVEL fl = 0;
    HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, NULL, 0, D3D11_SDK_VERSION, &dev, &fl, &ctx);
    CHECK(hr, "D3D11CreateDevice");
    printf("feature_level = 0x%x\n", (unsigned)fl);

    IDXGIDevice *dxgiDev = NULL; IDXGIAdapter *adapter = NULL; DXGI_ADAPTER_DESC desc;
    hr = ID3D11Device_QueryInterface(dev, &IID_IDXGIDevice, (void **)&dxgiDev); CHECK(hr, "QueryInterface IDXGIDevice");
    hr = IDXGIDevice_GetAdapter(dxgiDev, &adapter); CHECK(hr, "GetAdapter");
    hr = IDXGIAdapter_GetDesc(adapter, &desc); CHECK(hr, "GetDesc");
    char name[256]; WideCharToMultiByte(CP_UTF8, 0, desc.Description, -1, name, sizeof name, NULL, NULL);
    printf("adapter = %s (vendor 0x%04x, device 0x%04x, vram %llu MB)\n", name, desc.VendorId, desc.DeviceId,
           (unsigned long long)(desc.DedicatedVideoMemory >> 20));

    module_path("d3d11.dll"); module_path("dxgi.dll"); module_path("winemetal.dll"); module_path("wined3d.dll"); module_path("vulkan-1.dll");

    HMODULE comp = LoadLibraryA("d3dcompiler_47.dll");
    if (!comp) { printf("FAIL no d3dcompiler_47.dll\n"); return 2; }
    D3DCompileFn compile = (D3DCompileFn)(void *)GetProcAddress(comp, "D3DCompile");
    ID3DBlob *vsb = NULL, *psb = NULL, *err = NULL;
    hr = compile(VS, strlen(VS), "vs", NULL, NULL, "main", "vs_5_0", 0, 0, &vsb, &err); CHECK(hr, "compile VS");
    hr = compile(PS, strlen(PS), "ps", NULL, NULL, "main", "ps_5_0", 0, 0, &psb, &err); CHECK(hr, "compile PS");
    ID3D11VertexShader *vs = NULL; ID3D11PixelShader *ps = NULL;
    hr = ID3D11Device_CreateVertexShader(dev, ID3D10Blob_GetBufferPointer(vsb), ID3D10Blob_GetBufferSize(vsb), NULL, &vs); CHECK(hr, "CreateVertexShader");
    hr = ID3D11Device_CreatePixelShader(dev, ID3D10Blob_GetBufferPointer(psb), ID3D10Blob_GetBufferSize(psb), NULL, &ps); CHECK(hr, "CreatePixelShader");

    D3D11_TEXTURE2D_DESC td; memset(&td, 0, sizeof td);
    td.Width = 64; td.Height = 64; td.MipLevels = 1; td.ArraySize = 1; td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    td.SampleDesc.Count = 1; td.Usage = D3D11_USAGE_DEFAULT; td.BindFlags = D3D11_BIND_RENDER_TARGET;
    ID3D11Texture2D *rt = NULL, *staging = NULL; ID3D11RenderTargetView *rtv = NULL;
    hr = ID3D11Device_CreateTexture2D(dev, &td, NULL, &rt); CHECK(hr, "CreateTexture2D rt");
    hr = ID3D11Device_CreateRenderTargetView(dev, (ID3D11Resource *)rt, NULL, &rtv); CHECK(hr, "CreateRenderTargetView");
    td.Usage = D3D11_USAGE_STAGING; td.BindFlags = 0; td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    hr = ID3D11Device_CreateTexture2D(dev, &td, NULL, &staging); CHECK(hr, "CreateTexture2D staging");

    // Clear everything to a known blue, then draw red over the left half only.
    const float blue[4] = {0.0f, 0.0f, 1.0f, 1.0f};
    ID3D11DeviceContext_ClearRenderTargetView(ctx, rtv, blue);
    ID3D11DeviceContext_OMSetRenderTargets(ctx, 1, &rtv, NULL);
    D3D11_VIEWPORT vp = {0, 0, 32, 64, 0, 1};
    ID3D11DeviceContext_RSSetViewports(ctx, 1, &vp);
    ID3D11DeviceContext_IASetPrimitiveTopology(ctx, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ID3D11DeviceContext_VSSetShader(ctx, vs, NULL, 0);
    ID3D11DeviceContext_PSSetShader(ctx, ps, NULL, 0);
    ID3D11DeviceContext_Draw(ctx, 3, 0);
    ID3D11DeviceContext_CopyResource(ctx, (ID3D11Resource *)staging, (ID3D11Resource *)rt);

    D3D11_MAPPED_SUBRESOURCE map;
    hr = ID3D11DeviceContext_Map(ctx, (ID3D11Resource *)staging, 0, D3D11_MAP_READ, 0, &map); CHECK(hr, "Map");
    const unsigned char *row = (const unsigned char *)map.pData + 32 * map.RowPitch;
    const unsigned char *l = row + 8 * 4, *r = row + 48 * 4;
    printf("left pixel  = %u,%u,%u,%u (want 255,0,0,255)\n", l[0], l[1], l[2], l[3]);
    printf("right pixel = %u,%u,%u,%u (want 0,0,255,255)\n", r[0], r[1], r[2], r[3]);
    int ok = l[0] == 255 && l[1] == 0 && l[2] == 0 && l[3] == 255 && r[0] == 0 && r[1] == 0 && r[2] == 255 && r[3] == 255;
    ID3D11DeviceContext_Unmap(ctx, (ID3D11Resource *)staging, 0);
    printf(ok ? "RESULT pixels correct\n" : "RESULT pixels WRONG\n");
    return ok ? 0 : 1;
}
