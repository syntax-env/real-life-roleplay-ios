#pragma once

// Compatibility shim for the legacy RakNet sources when they are compiled for iOS.
// It intentionally contains no JNI, Android logging, BASS or libGTASA references.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>

#define RAKSAMP_CLIENT
#define NETCODE_CONNCOOKIELULZ 0x6969
#define SAMP_VERSION "0.3.7-R4"

inline void FLog(const char *, ...) {}
inline void MyLog(const char *, ...) {}
inline void MyLog2(const char *, ...) {}
inline void ChatLog(const char *, ...) {}
