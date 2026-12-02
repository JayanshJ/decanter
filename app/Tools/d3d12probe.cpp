// Direct3D 12 probe: creates a device on the first adapter, clears a render target to red on the
// GPU, copies it to a readback buffer and checks the pixel. Prints the adapter and which
// libraries answered. Exit code 0 only when the pixel is right.
#include <windows.h>
#include <d3d12.h>
#include <dxgi1_4.h>
#include <stdio.h>

static void module_path(const char *name) {
    char path[MAX_PATH] = "";
    HMODULE m = GetModuleHandleA(name);
    if (m && GetModuleFileNameA(m, path, sizeof path)) printf("module %s = %s\n", name, path);
    else printf("module %s = (not loaded)\n", name);
}

#define CHECK(hr, what) do { if (FAILED(hr)) { printf("FAIL %s hr=0x%08lx\n", what, (unsigned long)(hr)); return 2; } } while (0)

int main() {
    setvbuf(stdout, NULL, _IONBF, 0);
    const UINT W = 64, H = 64, PITCH = 256; // 64 pixels * 4 bytes; D3D12 wants 256-byte rows

    IDXGIFactory4 *factory = nullptr;
    CHECK(CreateDXGIFactory1(__uuidof(IDXGIFactory4), (void **)&factory), "CreateDXGIFactory1");
    IDXGIAdapter1 *adapter = nullptr;
    CHECK(factory->EnumAdapters1(0, &adapter), "EnumAdapters1");
    DXGI_ADAPTER_DESC1 ad = {};
    adapter->GetDesc1(&ad);
    printf("adapter = %ls\n", ad.Description);

    ID3D12Device *device = nullptr;
    CHECK(D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, __uuidof(ID3D12Device), (void **)&device), "D3D12CreateDevice");

    D3D12_COMMAND_QUEUE_DESC qd = {};
    qd.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    ID3D12CommandQueue *queue = nullptr;
    CHECK(device->CreateCommandQueue(&qd, __uuidof(ID3D12CommandQueue), (void **)&queue), "CreateCommandQueue");
    ID3D12CommandAllocator *alloc = nullptr;
    CHECK(device->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, __uuidof(ID3D12CommandAllocator), (void **)&alloc), "CreateCommandAllocator");
    ID3D12GraphicsCommandList *list = nullptr;
    CHECK(device->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc, nullptr, __uuidof(ID3D12GraphicsCommandList), (void **)&list), "CreateCommandList");

    D3D12_DESCRIPTOR_HEAP_DESC hd = {};
    hd.Type = D3D12_DESCRIPTOR_HEAP_TYPE_RTV;
    hd.NumDescriptors = 1;
    ID3D12DescriptorHeap *heap = nullptr;
    CHECK(device->CreateDescriptorHeap(&hd, __uuidof(ID3D12DescriptorHeap), (void **)&heap), "CreateDescriptorHeap");

    D3D12_HEAP_PROPERTIES gpu = {};
    gpu.Type = D3D12_HEAP_TYPE_DEFAULT;
    D3D12_RESOURCE_DESC td = {};
    td.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
    td.Width = W; td.Height = H; td.DepthOrArraySize = 1; td.MipLevels = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET;
    ID3D12Resource *target = nullptr;
    CHECK(device->CreateCommittedResource(&gpu, D3D12_HEAP_FLAG_NONE, &td, D3D12_RESOURCE_STATE_RENDER_TARGET, nullptr,
                                          __uuidof(ID3D12Resource), (void **)&target), "CreateCommittedResource(target)");

    D3D12_HEAP_PROPERTIES rb = {};
    rb.Type = D3D12_HEAP_TYPE_READBACK;
    D3D12_RESOURCE_DESC bd = {};
    bd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
    bd.Width = PITCH * H; bd.Height = 1; bd.DepthOrArraySize = 1; bd.MipLevels = 1;
    bd.SampleDesc.Count = 1;
    bd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    ID3D12Resource *readback = nullptr;
    CHECK(device->CreateCommittedResource(&rb, D3D12_HEAP_FLAG_NONE, &bd, D3D12_RESOURCE_STATE_COPY_DEST, nullptr,
                                          __uuidof(ID3D12Resource), (void **)&readback), "CreateCommittedResource(readback)");

    D3D12_CPU_DESCRIPTOR_HANDLE rtv = heap->GetCPUDescriptorHandleForHeapStart();
    device->CreateRenderTargetView(target, nullptr, rtv);
    const float red[4] = {1.0f, 0.0f, 0.0f, 1.0f};
    list->ClearRenderTargetView(rtv, red, 0, nullptr);

    D3D12_RESOURCE_BARRIER barrier = {};
    barrier.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
    barrier.Transition.pResource = target;
    barrier.Transition.Subresource = D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES;
    barrier.Transition.StateBefore = D3D12_RESOURCE_STATE_RENDER_TARGET;
    barrier.Transition.StateAfter = D3D12_RESOURCE_STATE_COPY_SOURCE;
    list->ResourceBarrier(1, &barrier);

    D3D12_TEXTURE_COPY_LOCATION dst = {}, src = {};
    dst.pResource = readback;
    dst.Type = D3D12_TEXTURE_COPY_TYPE_PLACED_FOOTPRINT;
    dst.PlacedFootprint.Footprint.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    dst.PlacedFootprint.Footprint.Width = W;
    dst.PlacedFootprint.Footprint.Height = H;
    dst.PlacedFootprint.Footprint.Depth = 1;
    dst.PlacedFootprint.Footprint.RowPitch = PITCH;
    src.pResource = target;
    src.Type = D3D12_TEXTURE_COPY_TYPE_SUBRESOURCE_INDEX;
    list->CopyTextureRegion(&dst, 0, 0, 0, &src, nullptr);
    CHECK(list->Close(), "Close");

    ID3D12CommandList *lists[] = {list};
    queue->ExecuteCommandLists(1, lists);
    ID3D12Fence *fence = nullptr;
    CHECK(device->CreateFence(0, D3D12_FENCE_FLAG_NONE, __uuidof(ID3D12Fence), (void **)&fence), "CreateFence");
    HANDLE done = CreateEventA(nullptr, FALSE, FALSE, nullptr);
    CHECK(queue->Signal(fence, 1), "Signal");
    CHECK(fence->SetEventOnCompletion(1, done), "SetEventOnCompletion");
    if (WaitForSingleObject(done, 10000) != WAIT_OBJECT_0) { printf("FAIL the GPU did not finish within 10 s\n"); return 2; }

    unsigned char *pixels = nullptr;
    D3D12_RANGE range = {0, (SIZE_T)PITCH * H};
    CHECK(readback->Map(0, &range, (void **)&pixels), "Map");
    unsigned char *mid = pixels + (H / 2) * PITCH + (W / 2) * 4;
    printf("pixel = %u %u %u %u\n", mid[0], mid[1], mid[2], mid[3]);
    int right = mid[0] == 255 && mid[1] == 0 && mid[2] == 0 && mid[3] == 255;

    module_path("d3d12.dll");
    module_path("d3d12core.dll");
    module_path("dxgi.dll");
    module_path("wined3d.dll");
    module_path("vulkan-1.dll");
    module_path("winemetal.dll");
    printf(right ? "PASS\n" : "FAIL wrong pixel\n");
    return right ? 0 : 1;
}
