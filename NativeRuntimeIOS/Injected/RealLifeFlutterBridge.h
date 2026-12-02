#pragma once
#import <UIKit/UIKit.h>
#include <cstdint>

// Hosts FlutterViewController (dynamically resolved from Flutter.framework + App.framework)
// as a transparent overlay over GTA:SA's UIWindow and exports the exact C FFI surface
// expected by RealLifeCrossPlatform/flutter_app/lib/ffi/samp_bindings.dart!
@interface RealLifeFlutterBridge : NSObject

+ (instancetype)shared;

// Returns YES if Flutter.framework + App.framework with Real Life Flutter UI are available
- (BOOL)isFlutterOverlayAvailable;

// Mounts transparent Flutter overlay on top of the active GTA:SA UIWindow.
// Returns YES if mounted; NO if Flutter is unavailable (caller falls back to UIKit overlay).
- (BOOL)mountOverlayInWindow:(UIWindow *)window;

// Passes touch events through transparent Flutter regions to GTA:SA underneath
- (void)setOverlayInteractive:(BOOL)interactive;

@end

#ifdef __cplusplus
extern "C" {
#endif

// Exact C FFI symbols matching flutter_app/lib/ffi/samp_bindings.dart (DynamicLibrary.process() on iOS)
__attribute__((visibility("default"))) const char* samp_core_version(void);
__attribute__((visibility("default"))) void* samp_create(const char* game_data_dir);
__attribute__((visibility("default"))) void samp_destroy(void* handle);
__attribute__((visibility("default"))) bool samp_connect(void* handle, const char* host, uint16_t port, const char* nickname, const char* password);
__attribute__((visibility("default"))) void samp_disconnect(void* handle);
__attribute__((visibility("default"))) bool samp_is_running(void* handle);
__attribute__((visibility("default"))) void samp_tick(void* handle);
__attribute__((visibility("default"))) bool samp_send_chat(void* handle, const char* text);
__attribute__((visibility("default"))) bool samp_send_command(void* handle, const char* cmd);
__attribute__((visibility("default"))) bool samp_send_dialog_response(void* handle, int16_t dialog_id, uint8_t button_id, int16_t list_item, const char* input_text);
__attribute__((visibility("default"))) bool samp_request_spawn(void* handle);
__attribute__((visibility("default"))) bool samp_request_scoreboard(void* handle);
__attribute__((visibility("default"))) bool samp_send_cef_event(void* handle, const char* payload);
__attribute__((visibility("default"))) bool samp_select_weapon(void* handle, uint8_t weapon_id);
__attribute__((visibility("default"))) bool samp_toggle_vehicle_lock(void* handle);
__attribute__((visibility("default"))) bool samp_enter_as_passenger(void* handle);
__attribute__((visibility("default"))) int32_t samp_poll_event_json(void* handle, char* out_buf, int32_t cap);

#ifdef __cplusplus
}
#endif
