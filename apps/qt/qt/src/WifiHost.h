#pragma once

#include <QString>
#include <QVariantList>

#include "quoin_bridge.h"

// The machine's WLAN, as the window shows it and as the guest's IWIFI is answered from.
//
// This is the platform adapter the interface's own classes do not have: Windows answers it through
// the WLAN API, and a platform this build has no code for answers "no radio" rather than a made-up
// network list. The manager owns one for its lifetime; the callbacks below are the C seam a session
// is handed, and they read the same snapshot the page draws.
class WifiHost {
public:
    // How a radio answers a title. `Direct` follows the machine's own adapter (the network is the
    // player's choice in the operating system); `Internal` keeps everything inside QuoinHLE for
    // future multi-instance play; `Off` reports no radio at all.
    enum class Mode { Direct = 0, Internal = 1, Off = 2 };

public:
    struct Device {
        QString address;   // "AA:BB:CC:DD:EE:FF", as the adapter prints it
        QString name;
        /// What the class-of-device word says it is: "computer", "phone", "audio", …
        QString kind;
        bool paired = false;
        bool connected = false;
    };

    struct Network {
        QString ssid;
        int signal = 0;       // 0..100, the WLAN API's quality
        bool secure = false;
        bool connected = false;
        bool saved = false;   // a profile the machine holds, so a connect can use it
    };

    WifiHost();
    ~WifiHost();
    WifiHost(const WifiHost &) = delete;
    WifiHost &operator=(const WifiHost &) = delete;

    // Re-read the adapter, the current connection and the visible networks. Cheap enough to call
    // when the page opens and when the player asks; not on a timer.
    void refresh();

    // "connected", "disconnected", or "no radio" when the machine has no WLAN adapter this build
    // can read.
    QString state() const;
    QString currentSsid() const;
    QVariantList networks() const;

    // The Bluetooth side: the `AEEBT_RADIO_*` bits (zero when the machine has no radio), the local
    // adapter's name, and the devices the machine remembers.
    quint32 btRadio() const;
    QString btName() const;
    QVariantList btDevices() const;
    // The emulator's own Bluetooth switch. Off answers a title with "no radio" whatever the host
    // owns; the machine's adapter is not touched.
    void setBtEnabled(bool on);
    bool btEnabled() const;

    void setWifiMode(Mode mode);
    Mode wifiMode() const;
    void setBtMode(Mode mode);
    Mode btMode() const;

    // Ask the adapter to join a saved network. Returns false with `why` filled when the machine has
    // no profile by that name, or the request was refused.
    bool connectTo(const QString &ssid, QString *why);

    // Drop the current connection. The saved profile stays, so joining again needs no credentials.
    bool disconnect(QString *why);

    // Whether this build has an adapter at all (the page says so rather than showing an empty list
    // as if no network were in range).
    bool available() const;

    // The C seam a guest session is handed. The callbacks read the snapshot above; the session keeps
    // this object alive through its context pointer.
    quoin_radio_host radioHost();

    // What the guest would see through that seam, as text: the profile ids `IWIFI` enumerates and
    // the SSID `LoadOptions` answers for each. The wireless page's test prints it, so the callback
    // path is exercised rather than only the page's own snapshot.
    QString guestReport();

private:
    struct Impl;
    Impl *d = nullptr;

    static size_t profilesCallback(void *ctx, uint32_t *ids, size_t cap);
    static uint32_t btRadioCallback(void *ctx);
    static const uint16_t *btNameCallback(void *ctx);
    static size_t btDevicesCallback(void *ctx, quoin_bt_device *devices, size_t cap);
    static uint32_t internalNetworkCallback(void *ctx);
    static uint32_t sppOpenCallback(void *ctx, const uint8_t *address, uint32_t channel,
                                    uint32_t *link);
    static int32_t sppReadCallback(void *ctx, uint32_t link, uint8_t *buffer, uint32_t cap);
    static int32_t sppWriteCallback(void *ctx, uint32_t link, const uint8_t *data, uint32_t len);
    static void sppCloseCallback(void *ctx, uint32_t link);
    static size_t loadCallback(void *ctx, uint32_t id, quoin_wifi_opt *opts, size_t cap);
    static uint32_t commitCallback(void *ctx, uint32_t id, const quoin_wifi_opt *opts, size_t count);
    static void statisticsCallback(void *ctx, uint32_t *tx, uint32_t *rx);
};
