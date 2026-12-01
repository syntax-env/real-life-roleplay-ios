#include "SampIOSSession.h"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>

int main(int argc, char **argv) {
    const char *host = argc > 1 ? argv[1] : "192.168.100.210";
    unsigned short port = static_cast<unsigned short>(argc > 2 ? std::atoi(argv[2]) : 7777);
    const char *nick = argc > 3 ? argv[3] : "RealLifeProbe";
    std::atomic<bool> done{false};
    std::atomic<bool> initGame{false};
    zonaapple::SampIOSSession session;
    if (!session.start(host, port, nick, "", [&](const zonaapple::SampStatus &s) {
        std::printf("phase=%d connected=%d join=%d init=%d ping=%d | %s\n",
                    static_cast<int>(s.phase), s.transportConnected, s.joinSent,
                    s.initGameReceived, s.ping, s.message.c_str());
        std::fflush(stdout);
        if (s.initGameReceived) { initGame = true; done = true; }
        if (s.phase == zonaapple::SampPhase::ConnectionFailed ||
            s.phase == zonaapple::SampPhase::ServerFull ||
            s.phase == zonaapple::SampPhase::Banned ||
            s.phase == zonaapple::SampPhase::InvalidPassword ||
            s.phase == zonaapple::SampPhase::Disconnected) done = true;
    })) return 2;

    for (int i = 0; i < 200 && !done; ++i) std::this_thread::sleep_for(std::chrono::milliseconds(100));
    session.stop();
    return initGame ? 0 : 3;
}
