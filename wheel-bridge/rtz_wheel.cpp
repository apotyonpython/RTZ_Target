// Optional Windows x64 VISE companion. Reads only vertical wheel messages
// while RTZ Target owns an active lease, Alt is down and the game is foreground.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <atomic>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string_view>
#include "vise.h"

namespace {
const vise_host_api_v1* host = nullptr;
vise_handle_t subscription{}, ticker{};
HANDLE stop_event = nullptr, worker = nullptr;
HMODULE module = nullptr;
std::atomic<ULONGLONG> expires{0};
std::atomic<int> pending{0};
std::atomic<bool> hook_ready{false};

vise_str_view_t view(std::string_view s) { return {s.data(), s.size()}; }
void emit(std::string_view name, std::string_view value) {
    (void)host->emit_event(host->ctx, view(name), view(value),
        VISE_EVENT_EMIT_DEFERRED | VISE_EVENT_EMIT_EXCLUDE_SELF);
}
bool accepting() {
    DWORD foreground_pid = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &foreground_pid);
    return foreground_pid == GetCurrentProcessId()
        && (GetAsyncKeyState(VK_LMENU) & 0x8000) != 0
        && GetTickCount64() < expires.load(std::memory_order_acquire);
}
void add_delta(int value) {
    int old = pending.load(std::memory_order_relaxed);
    do {
        // old is bounded; a wheel delta is a signed 16-bit integer.
        const int next = std::clamp(old + value, -1440, 1440);
        if (pending.compare_exchange_weak(old, next, std::memory_order_release,
            std::memory_order_relaxed)) return;
    } while (true);
}
LRESULT CALLBACK wheel_hook(int code, WPARAM message, LPARAM data) {
    if (code == HC_ACTION && message == WM_MOUSEWHEEL && data && accepting()) {
        const auto* info = reinterpret_cast<const MSLLHOOKSTRUCT*>(data);
        const int delta = static_cast<SHORT>(HIWORD(info->mouseData));
        if (delta) add_delta(delta);
    }
    // Don't consume OS events or alter movement, mouse-look or keyboard input.
    return CallNextHookEx(nullptr, code, message, data);
}
DWORD WINAPI mouse_thread(void*) {
    MSG message{};
    PeekMessageW(&message, nullptr, 0, 0, PM_NOREMOVE);
    HHOOK hook = SetWindowsHookExW(WH_MOUSE_LL, wheel_hook, module, 0);
    if (!hook) return 1;
    hook_ready.store(true, std::memory_order_release);
    for (;;) {
        const auto result = MsgWaitForMultipleObjects(1, &stop_event, FALSE, INFINITE, QS_ALLINPUT);
        if (result != WAIT_OBJECT_0 + 1) break;
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
            if (message.message == WM_QUIT) goto finish;
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
finish:
    hook_ready.store(false, std::memory_order_release);
    UnhookWindowsHookEx(hook);
    return 0;
}
void VISE_CALL capture(void*, vise_str_view_t, vise_str_view_t payload) {
    if (payload.data && std::string_view(payload.data, payload.len) == "true") {
        expires.store(GetTickCount64() + 450, std::memory_order_release);
        emit("rtz.wheel.ready", hook_ready.load(std::memory_order_acquire) ? "true" : "false");
    } else {
        expires.store(0, std::memory_order_release);
        pending.store(0, std::memory_order_release);
    }
}
void VISE_CALL tick(void*, double) {
    int delta = pending.exchange(0, std::memory_order_acq_rel);
    if (delta && accepting() && hook_ready.load(std::memory_order_acquire)) {
        char json[24]{};
        std::snprintf(json, sizeof(json), "%d", delta);
        emit("rtz.wheel.delta", json);
    }
}
void cleanup() {
    expires.store(0);
    if (ticker.id) host->unregister_tick(host->ctx, ticker);
    if (subscription.id) host->unsubscribe_event(host->ctx, subscription);
    ticker = {}; subscription = {};
    if (stop_event) SetEvent(stop_event);
    if (worker) { WaitForSingleObject(worker, INFINITE); CloseHandle(worker); worker = nullptr; }
    if (stop_event) { CloseHandle(stop_event); stop_event = nullptr; }
    pending.store(0);
    host = nullptr;
}
}
BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) module = instance;
    return TRUE;
}
VISE_PLUGIN_ENTRY(const vise_host_api_v1* api, vise_plugin_info_v1* info) {
    if (!api || !info
        || api->abi_major != 1 || api->abi_minor < 3
        || api->size < offsetof(vise_host_api_v1, emit_event) + sizeof(api->emit_event)
        || !api->register_tick || !api->unregister_tick || !api->subscribe_event
        || !api->unsubscribe_event || !api->emit_event) return VISE_ERR_ABI_MISMATCH;
    host = api;
    stop_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!stop_event) { cleanup(); return VISE_ERR_INTERNAL; }
    worker = CreateThread(nullptr, 0, mouse_thread, nullptr, 0, nullptr);
    if (!worker) { cleanup(); return VISE_ERR_INTERNAL; }
    auto status = api->subscribe_event(api->ctx, view("rtz.wheel.capture"), capture, nullptr, &subscription);
    if (status != VISE_OK) { cleanup(); return status; }
    status = api->register_tick(api->ctx, tick, nullptr, &ticker);
    if (status != VISE_OK) { cleanup(); return status; }
    info->size = sizeof(*info);
    info->abi_major = 1;
    info->abi_minor = 3;
    info->name = view("RTZ Wheel");
    info->version = view("0.1.2");
    info->author = view("RTZ");
    if (api->log) api->log(api->ctx, VISE_LOG_INFO, view("RTZ Wheel: loaded; waiting for target lease"));
    return VISE_OK;
}
VISE_PLUGIN_SHUTDOWN(const vise_host_api_v1*) { cleanup(); }
