#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Native iOS implementation of the aurora-mp/omp-cef v1.4.2 client transport
// (UDP gamePort+2, X25519 + BLAKE2b-512 + XSalsa20-Poly1305 + KCP + .pak VFS).
@interface OmpCefClient : NSObject

+ (instancetype)shared;

// Optional status/diagnostic callback (invoked on arbitrary thread).
@property(nonatomic, copy, nullable) void (^onStatusMessage)(NSString *message);

// Start handshake against host:(gamePort + 2) for the given SA-MP playerId.
- (void)startWithHost:(NSString *)host gamePort:(uint16_t)gamePort playerId:(int32_t)playerId;

// Stop transport, close UDP socket, and destroy active omp-cef browsers.
- (void)stop;

// Send a client JS event (window.cef.emit) to the omp-cef server plugin over KCP.
- (void)sendClientEventForBrowser:(NSInteger)browserId eventName:(NSString *)eventName args:(NSArray *)args;

// VFS lookup for http://cef/<resource>/<internalPath> (rewritten to rlcef://).
- (nullable NSData *)vfsDataForResource:(NSString *)resource internalPath:(NSString *)internalPath;

@end

NS_ASSUME_NONNULL_END
