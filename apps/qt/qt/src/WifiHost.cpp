#include "WifiHost.h"

#include "quoin_bridge.h"

#include <QHash>
#include <QMutex>
#include <QMutexLocker>
#include <QSet>
#include <QStringList>

#include <algorithm>
#include <string>

#ifdef Q_OS_WIN
#include <winsock2.h>
#include <ws2bth.h>
#include <windows.h>
#include <wlanapi.h>
#include <BluetoothAPIs.h>
#endif

namespace {

/// The major class bits of a class-of-device word, as a short word the page prints.
QString device_kind(quint32 cod)
{
    switch ((cod >> 8) & 0x1f) {
    case 1: return QStringLiteral("computer");
    case 2: return QStringLiteral("phone");
    case 4: return QStringLiteral("audio");
    case 5: return QStringLiteral("peripheral");
    case 6: return QStringLiteral("imaging");
    case 7: return QStringLiteral("wearable");
    case 8: return QStringLiteral("toy");
    default: return QStringLiteral("other");
    }
}

} // namespace

struct WifiHost::Impl {
    // The page reads this from the window's thread while a running session may be answering
    // `IWIFI` from the guest's; one recursive lock covers both, and the callbacks that re-enter
    // (commit -> connect -> refresh) do not deadlock on it.
    mutable QRecursiveMutex mutex;
    bool open = false;        // this build can read an adapter
    bool connected = false;
    QString state;
    QString ssid;
    QVector<Network> nets;
    QStringList saved;        // stable order, so id 1..N map to the same profile
    // Bluetooth: the radio bits, the local name, and the remembered devices.
    quint32 bt_radio = 0;
    bool bt_enabled = true;
    Mode wifi_mode = Mode::Direct;
    Mode bt_mode = Mode::Direct;
    QString bt_name;
    QVector<Device> bt_devices;
    QVector<QVector<char16_t>> bt_scratch;  // name storage the guest reads after a call returns
    // Live SPP streams, by the handle the guest holds.
    QHash<quint32, SOCKET> spp;
    quint32 next_spp = 1;
    bool wsa = false;
#ifdef Q_OS_WIN
    HANDLE handle = nullptr;
    GUID guid{};
#endif
    // The UTF-16 storage the guest's `IWIFI::LoadOptions` answers point at. The core copies each
    // string out before it returns, so one buffer per call is enough; it is cleared at the start of
    // every load.
    mutable QVector<QByteArray> scratch;

    Impl() : state(QStringLiteral("no radio")) {}
};

WifiHost::WifiHost() : d(new Impl) {
#ifdef Q_OS_WIN
    WSADATA data{};
    d->wsa = WSAStartup(MAKEWORD(2, 2), &data) == 0;
#endif
    refresh();
}

WifiHost::~WifiHost() {
#ifdef Q_OS_WIN
    for (SOCKET socket : d->spp)
        closesocket(socket);
    d->spp.clear();
    if (d->wsa)
        WSACleanup();
    if (d->handle) {
        WlanCloseHandle(d->handle, nullptr);
        d->handle = nullptr;
    }
#endif
    delete d;
}

bool WifiHost::available() const {
    QMutexLocker lock(&d->mutex);
    return d->open;
}

QString WifiHost::state() const {
    QMutexLocker lock(&d->mutex);
    return d->state;
}

QString WifiHost::currentSsid() const {
    QMutexLocker lock(&d->mutex);
    return d->ssid;
}

QVariantList WifiHost::networks() const {
    QMutexLocker lock(&d->mutex);
    QVariantList out;
    for (const Network &net : d->nets) {
        QVariantMap row;
        row.insert(QStringLiteral("ssid"), net.ssid);
        row.insert(QStringLiteral("signal"), net.signal);
        row.insert(QStringLiteral("secure"), net.secure);
        row.insert(QStringLiteral("security"), net.secure ? QStringLiteral("secured")
                                                            : QStringLiteral("open"));
        row.insert(QStringLiteral("connected"), net.connected);
        row.insert(QStringLiteral("saved"), net.saved);
        out.append(row);
    }
    return out;
}

quint32 WifiHost::btRadio() const {
    QMutexLocker lock(&d->mutex);
    return d->bt_enabled ? d->bt_radio : 0;
}

void WifiHost::setWifiMode(Mode mode) {
    QMutexLocker lock(&d->mutex);
    d->wifi_mode = mode;
}

WifiHost::Mode WifiHost::wifiMode() const {
    QMutexLocker lock(&d->mutex);
    return d->wifi_mode;
}

void WifiHost::setBtMode(Mode mode) {
    QMutexLocker lock(&d->mutex);
    d->bt_mode = mode;
}

WifiHost::Mode WifiHost::btMode() const {
    QMutexLocker lock(&d->mutex);
    return d->bt_mode;
}

void WifiHost::setBtEnabled(bool on) {
    QMutexLocker lock(&d->mutex);
    d->bt_enabled = on;
}

bool WifiHost::btEnabled() const {
    QMutexLocker lock(&d->mutex);
    return d->bt_enabled;
}

QString WifiHost::btName() const {
    QMutexLocker lock(&d->mutex);
    return d->bt_enabled ? d->bt_name : QString();
}

QVariantList WifiHost::btDevices() const {
    QMutexLocker lock(&d->mutex);
    QVariantList out;
    if (!d->bt_enabled)
        return out;
    for (const Device &device : d->bt_devices) {
        QVariantMap row;
        row.insert(QStringLiteral("address"), device.address);
        row.insert(QStringLiteral("name"), device.name);
        row.insert(QStringLiteral("kind"), device.kind);
        row.insert(QStringLiteral("paired"), device.paired);
        row.insert(QStringLiteral("connected"), device.connected);
        out.append(row);
    }
    return out;
}

void WifiHost::refresh() {
    QMutexLocker lock(&d->mutex);
    d->nets.clear();
    d->saved.clear();
    d->connected = false;
    d->ssid.clear();
#ifdef Q_OS_WIN
    if (!d->handle) {
        DWORD version = 0;
        if (WlanOpenHandle(2, nullptr, &version, &d->handle) != ERROR_SUCCESS) {
            d->handle = nullptr;
            d->open = false;
            d->state = QStringLiteral("no radio");
            return;
        }
    }
    PWLAN_INTERFACE_INFO_LIST interfaces = nullptr;
    if (WlanEnumInterfaces(d->handle, nullptr, &interfaces) != ERROR_SUCCESS || !interfaces
        || interfaces->dwNumberOfItems == 0) {
        if (interfaces)
            WlanFreeMemory(interfaces);
        d->open = false;
        d->state = QStringLiteral("no radio");
        return;
    }
    d->guid = interfaces->InterfaceInfo[0].InterfaceGuid;
    WlanFreeMemory(interfaces);
    d->open = true;

    // The current connection, if any.
    PWLAN_CONNECTION_ATTRIBUTES attributes = nullptr;
    DWORD size = 0;
    WLAN_OPCODE_VALUE_TYPE opcode = wlan_opcode_value_type_invalid;
    if (WlanQueryInterface(d->handle, &d->guid, wlan_intf_opcode_current_connection, nullptr, &size,
                           reinterpret_cast<PVOID *>(&attributes), &opcode)
            == ERROR_SUCCESS
        && attributes) {
        if (attributes->isState == wlan_interface_state_connected) {
            d->connected = true;
            d->ssid = QString::fromWCharArray(attributes->strProfileName);
        }
        WlanFreeMemory(attributes);
    }

    // The saved profiles: these are what a connect can use, and what the guest's profile ids name.
    QSet<QString> saved;
    PWLAN_PROFILE_INFO_LIST profiles = nullptr;
    if (WlanGetProfileList(d->handle, &d->guid, nullptr, &profiles) == ERROR_SUCCESS && profiles) {
        for (DWORD i = 0; i < profiles->dwNumberOfItems; ++i)
            saved.insert(QString::fromWCharArray(profiles->ProfileInfo[i].strProfileName));
        WlanFreeMemory(profiles);
    }
    d->saved = QStringList(saved.begin(), saved.end());
    d->saved.sort(Qt::CaseInsensitive);

    // What is in range. A network with no SSID is hidden and has nothing a player could pick.
    PWLAN_AVAILABLE_NETWORK_LIST available = nullptr;
    if (WlanGetAvailableNetworkList(d->handle, &d->guid, 0, nullptr, &available) == ERROR_SUCCESS
        && available) {
        for (DWORD i = 0; i < available->dwNumberOfItems; ++i) {
            const WLAN_AVAILABLE_NETWORK &entry = available->Network[i];
            if (entry.dot11Ssid.uSSIDLength == 0)
                continue;
            Network net;
            net.ssid = QString::fromUtf8(reinterpret_cast<const char *>(entry.dot11Ssid.ucSSID),
                                         static_cast<int>(entry.dot11Ssid.uSSIDLength));
            net.signal = static_cast<int>(entry.wlanSignalQuality);
            net.secure = entry.bSecurityEnabled != 0;
            net.saved = saved.contains(net.ssid)
                        || (entry.dwFlags & WLAN_AVAILABLE_NETWORK_HAS_PROFILE) != 0;
            net.connected = d->connected && net.ssid == d->ssid;
            // One row per network, not per BSSID: an SSID heard by two radios is still one thing a
            // player picks, and the list showed the same name twice.
            const bool duplicate = std::any_of(d->nets.begin(), d->nets.end(),
                                               [&](const Network &seen) { return seen.ssid == net.ssid; });
            if (!duplicate)
                d->nets.push_back(net);
        }
        WlanFreeMemory(available);
    }
    // A saved profile that is out of range is still connectable, and hiding it would make the list
    // look as if the machine had forgotten it.
    for (const QString &name : d->saved) {
        const bool listed = std::any_of(d->nets.begin(), d->nets.end(),
                                        [&](const Network &net) { return net.ssid == name; });
        if (!listed) {
            Network net;
            net.ssid = name;
            net.signal = -1;
            net.saved = true;
            d->nets.push_back(net);
        }
    }
    std::sort(d->nets.begin(), d->nets.end(), [](const Network &a, const Network &b) {
        if (a.connected != b.connected)
            return a.connected;
        if (a.signal != b.signal)
            return a.signal > b.signal;
        return a.ssid.compare(b.ssid, Qt::CaseInsensitive) < 0;
    });
    d->state = d->connected ? QStringLiteral("connected") : QStringLiteral("disconnected");

    // Bluetooth: the local radio and the devices the machine remembers. A machine with no radio
    // answers zero, which is `AEEBT_RADIO_OFF`'s "no radio at all" rather than "present but off".
    d->bt_radio = 0;
    d->bt_name.clear();
    d->bt_devices.clear();
    BLUETOOTH_FIND_RADIO_PARAMS radio_params{};
    radio_params.dwSize = sizeof(radio_params);
    HANDLE radio = nullptr;
    HANDLE radio_search = BluetoothFindFirstRadio(&radio_params, &radio);
    if (radio_search) {
        BLUETOOTH_RADIO_INFO radio_info{};
        radio_info.dwSize = sizeof(radio_info);
        if (BluetoothGetRadioInfo(radio, &radio_info) == ERROR_SUCCESS) {
            d->bt_radio = 2; // AEEBT_RADIO_IDLE
            d->bt_name = QString::fromWCharArray(radio_info.szName);
        }
        BluetoothFindRadioClose(radio_search);
        if (radio)
            CloseHandle(radio);
    }
    if (d->bt_radio != 0) {
        BLUETOOTH_DEVICE_SEARCH_PARAMS search{};
        search.dwSize = sizeof(search);
        search.fReturnAuthenticated = TRUE;
        search.fReturnRemembered = TRUE;
        search.fReturnConnected = TRUE;
        search.fReturnUnknown = FALSE;
        search.fIssueInquiry = FALSE;
        search.cTimeoutMultiplier = 1;
        BLUETOOTH_DEVICE_INFO device{};
        device.dwSize = sizeof(device);
        HANDLE device_search = BluetoothFindFirstDevice(&search, &device);
        if (device_search) {
            do {
                Device entry;
                entry.address = QStringLiteral("%1:%2:%3:%4:%5:%6")
                                    .arg(device.Address.rgBytes[5], 2, 16, QLatin1Char('0'))
                                    .arg(device.Address.rgBytes[4], 2, 16, QLatin1Char('0'))
                                    .arg(device.Address.rgBytes[3], 2, 16, QLatin1Char('0'))
                                    .arg(device.Address.rgBytes[2], 2, 16, QLatin1Char('0'))
                                    .arg(device.Address.rgBytes[1], 2, 16, QLatin1Char('0'))
                                    .arg(device.Address.rgBytes[0], 2, 16, QLatin1Char('0'))
                                    .toUpper();
                entry.name = QString::fromWCharArray(device.szName);
                entry.kind = device_kind(device.ulClassofDevice);
                entry.paired = device.fAuthenticated || device.fRemembered;
                entry.connected = device.fConnected;
                d->bt_devices.push_back(entry);
            } while (BluetoothFindNextDevice(device_search, &device));
            BluetoothFindDeviceClose(device_search);
        }
    }
#else
    d->open = false;
    d->state = QStringLiteral("no radio");
#endif
}

bool WifiHost::connectTo(const QString &ssid, QString *why) {
    QMutexLocker lock(&d->mutex);
#ifdef Q_OS_WIN
    if (!d->open) {
        *why = QStringLiteral("this machine has no WLAN adapter");
        return false;
    }
    if (!d->saved.contains(ssid)) {
        *why = QStringLiteral("no saved profile named %1").arg(ssid);
        return false;
    }
    std::wstring profile = ssid.toStdWString();
    WLAN_CONNECTION_PARAMETERS parameters{};
    parameters.wlanConnectionMode = wlan_connection_mode_profile;
    parameters.strProfile = profile.c_str();
    parameters.dot11BssType = dot11_BSS_type_any;
    const DWORD answer = WlanConnect(d->handle, &d->guid, &parameters, nullptr);
    if (answer != ERROR_SUCCESS) {
        *why = QStringLiteral("the adapter refused the request (%1)").arg(answer);
        return false;
    }
    refresh();
    return true;
#else
    Q_UNUSED(ssid);
    *why = QStringLiteral("this platform has no WLAN bridge yet");
    return false;
#endif
}

QString WifiHost::guestReport() {
    quoin_radio_host host = radioHost();
    size_t count = host.wifi_profiles(host.ctx, nullptr, 0);
    QVector<uint32_t> ids(static_cast<int>(count));
    count = host.wifi_profiles(host.ctx, ids.data(), ids.size());
    QString out = QStringLiteral("guest profiles=%1").arg(count);
    for (size_t i = 0; i < count; ++i) {
        quoin_wifi_opt options[4]{};
        const size_t filled = host.wifi_load(host.ctx, ids[i], options, 4);
        QString ssid;
        for (size_t j = 0; j < filled; ++j) {
            if (options[j].kind == 1 && options[j].text) {
                for (const uint16_t *unit = options[j].text; *unit; ++unit)
                    ssid.append(QChar(*unit));
            }
        }
        out += QStringLiteral("\n  id=%1 ssid=%2 options=%3").arg(ids[i]).arg(ssid).arg(filled);
    }
    out += QStringLiteral("\ninternal=%1").arg(
        (d->wifi_mode == Mode::Internal || d->bt_mode == Mode::Internal) ? 1 : 0);
    out += QStringLiteral("\nguest bt radio=%1 name=%2")
               .arg(host.bt_radio_state ? host.bt_radio_state(host.ctx) : 0)
               .arg(host.bt_name ? QString::fromUtf16(host.bt_name(host.ctx)) : QString());
    if (host.bt_devices) {
        quoin_bt_device devices[8]{};
        const size_t count = host.bt_devices(host.ctx, devices, 8);
        out += QStringLiteral(" devices=%1").arg(count);
        for (size_t i = 0; i < count && i < 8; ++i) {
            out += QStringLiteral("\n  bt %1 paired=%2 connected=%3")
                       .arg(QString::fromUtf16(devices[i].name))
                       .arg(devices[i].paired)
                       .arg(devices[i].connected);
        }
    }
    return out;
}

bool WifiHost::disconnect(QString *why) {
    QMutexLocker lock(&d->mutex);
#ifdef Q_OS_WIN
    if (!d->open) {
        *why = QStringLiteral("this machine has no WLAN adapter");
        return false;
    }
    if (!d->connected) {
        *why = QStringLiteral("nothing is connected");
        return false;
    }
    const DWORD answer = WlanDisconnect(d->handle, &d->guid, nullptr);
    if (answer != ERROR_SUCCESS) {
        *why = QStringLiteral("the adapter refused the request (%1)").arg(answer);
        return false;
    }
    refresh();
    return true;
#else
    *why = QStringLiteral("this platform has no WLAN bridge yet");
    return false;
#endif
}

quoin_radio_host WifiHost::radioHost() {
    quoin_radio_host host{};
    host.ctx = this;
    host.wifi_profiles = &WifiHost::profilesCallback;
    host.wifi_load = &WifiHost::loadCallback;
    host.wifi_commit = &WifiHost::commitCallback;
    host.wifi_statistics = &WifiHost::statisticsCallback;
    host.bt_radio_state = &WifiHost::btRadioCallback;
    host.bt_name = &WifiHost::btNameCallback;
    host.bt_devices = &WifiHost::btDevicesCallback;
    host.internal_network = &WifiHost::internalNetworkCallback;
    host.spp_open = &WifiHost::sppOpenCallback;
    host.spp_read = &WifiHost::sppReadCallback;
    host.spp_write = &WifiHost::sppWriteCallback;
    host.spp_close = &WifiHost::sppCloseCallback;
    return host;
}

// The guest's view: profile 0 is the connection in use, and 1..N are the saved profiles in the
// order `saved` was sorted. The mapping is recomputed on every refresh and only changes when the
// machine's own profile list does.
size_t WifiHost::profilesCallback(void *ctx, uint32_t *ids, size_t cap) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    QVector<uint32_t> out;
    switch (host->d->wifi_mode) {
    case Mode::Off:
        break;
    case Mode::Internal:
        // One network that exists only here, already connected: the shape a title sees on a LAN.
        out.push_back(0);
        break;
    case Mode::Direct:
        if (host->d->connected && !host->d->ssid.isEmpty())
            out.push_back(0);
        for (int i = 0; i < host->d->saved.size(); ++i)
            out.push_back(static_cast<uint32_t>(i + 1));
        break;
    }
    if (ids) {
        for (int i = 0; i < out.size() && i < static_cast<int>(cap); ++i)
            ids[i] = static_cast<uint32_t>(out[i]);
    }
    return out.size();
}

size_t WifiHost::loadCallback(void *ctx, uint32_t id, quoin_wifi_opt *opts, size_t cap) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    QString ssid;
    if (host->d->wifi_mode == Mode::Off)
        return 0;
    if (host->d->wifi_mode == Mode::Internal) {
        if (id != 0)
            return 0;
        ssid = QStringLiteral("QuoinHLE");
    } else if (id == 0) {
        if (!host->d->connected)
            return 0;
        ssid = host->d->ssid;
    } else {
        const int index = static_cast<int>(id) - 1;
        if (index < 0 || index >= host->d->saved.size())
            return 0;
        ssid = host->d->saved.at(index);
    }
    host->d->scratch.clear();
    QByteArray units(reinterpret_cast<const char *>(ssid.utf16()),
                     (ssid.size() + 1) * static_cast<int>(sizeof(char16_t)));
    host->d->scratch.push_back(units);
    const size_t count = 2;
    if (opts && cap > 0) {
        opts[0].id = 0x00021800; // AEEWIFI_OPT_PROFILE_ID
        opts[0].kind = 0;
        opts[0].word = id;
        opts[0].text = nullptr;
        if (cap > 1) {
            opts[1].id = 0x00011800; // AEEWIFI_OPT_SSID
            opts[1].kind = 1;
            opts[1].word = 0;
            opts[1].text = reinterpret_cast<const uint16_t *>(host->d->scratch.last().constData());
        }
    }
    return count;
}

uint32_t WifiHost::commitCallback(void *ctx, uint32_t id, const quoin_wifi_opt *opts, size_t count) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    if (host->d->wifi_mode == Mode::Off)
        return 0;
    if (host->d->wifi_mode == Mode::Internal)
        return id == 0 ? 1 : 0; // the internal network needs no adapter work
    if (id != 0)
        return 0; // profiles other than the active one are the machine's own store
    for (size_t i = 0; i < count; ++i) {
        if (opts[i].id != 0x00011800 || opts[i].kind != 1 || !opts[i].text)
            continue;
        QString ssid;
        for (const uint16_t *unit = opts[i].text; *unit; ++unit)
            ssid.append(QChar(*unit));
        QString why;
        return host->connectTo(ssid, &why) ? 1 : 0;
    }
    return 0;
}

uint32_t WifiHost::internalNetworkCallback(void *ctx) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    // Either radio set to "internal" puts guest sockets on the loopback: that is the network the
    // title was told it is on.
    return (host->d->wifi_mode == Mode::Internal || host->d->bt_mode == Mode::Internal) ? 1 : 0;
}

uint32_t WifiHost::sppOpenCallback(void *ctx, const uint8_t *address, uint32_t channel,
                                    uint32_t *link) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
#ifdef Q_OS_WIN
    if (!host->d->wsa || !address || !link)
        return 0;
    // The guest's `BDAddress` keeps the octets the way the adapter prints them reversed: byte 0 is
    // the last printed octet, which is also the low byte of a Bluetooth address here.
    BTH_ADDR target = 0;
    for (int i = 0; i < 6; ++i)
        target |= static_cast<BTH_ADDR>(address[i]) << (8 * i);
    SOCKET socket = ::socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
    if (socket == INVALID_SOCKET)
        return 0;
    u_long nonblocking = 1;
    ioctlsocket(socket, FIONBIO, &nonblocking);
    SOCKADDR_BTH remote{};
    remote.addressFamily = AF_BTH;
    remote.btAddr = target;
    remote.port = channel;
    int answer = ::connect(socket, reinterpret_cast<sockaddr *>(&remote), sizeof(remote));
    if (answer == SOCKET_ERROR && WSAGetLastError() != WSAEWOULDBLOCK) {
        closesocket(socket);
        return 0;
    }
    if (answer == SOCKET_ERROR) {
        fd_set writable;
        FD_ZERO(&writable);
        FD_SET(socket, &writable);
        timeval timeout{4, 0};
        if (select(0, nullptr, &writable, nullptr, &timeout) <= 0) {
            closesocket(socket);
            return 0;
        }
        int error = 0;
        int length = sizeof(error);
        if (getsockopt(socket, SOL_SOCKET, SO_ERROR, reinterpret_cast<char *>(&error), &length) != 0
            || error != 0) {
            closesocket(socket);
            return 0;
        }
    }
    const quint32 handle = host->d->next_spp++;
    host->d->spp.insert(handle, socket);
    *link = handle;
    return 1;
#else
    Q_UNUSED(channel);
    Q_UNUSED(address);
    Q_UNUSED(link);
    return 0;
#endif
}

int32_t WifiHost::sppReadCallback(void *ctx, uint32_t link, uint8_t *buffer, uint32_t cap) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
#ifdef Q_OS_WIN
    const auto found = host->d->spp.constFind(link);
    if (found == host->d->spp.constEnd() || !buffer || cap == 0)
        return 0;
    // Non-blocking: nothing to read is an answer, not a wait; the guest polls again.
    const int answer = recv(*found, reinterpret_cast<char *>(buffer), static_cast<int>(cap), 0);
    return answer > 0 ? answer : 0;
#else
    Q_UNUSED(link);
    Q_UNUSED(buffer);
    Q_UNUSED(cap);
    return 0;
#endif
}

int32_t WifiHost::sppWriteCallback(void *ctx, uint32_t link, const uint8_t *data, uint32_t len) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
#ifdef Q_OS_WIN
    const auto found = host->d->spp.constFind(link);
    if (found == host->d->spp.constEnd() || !data || len == 0)
        return 0;
    const int answer = send(*found, reinterpret_cast<const char *>(data), static_cast<int>(len), 0);
    return answer > 0 ? answer : 0;
#else
    Q_UNUSED(link);
    Q_UNUSED(data);
    Q_UNUSED(len);
    return 0;
#endif
}

void WifiHost::sppCloseCallback(void *ctx, uint32_t link) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
#ifdef Q_OS_WIN
    const auto found = host->d->spp.find(link);
    if (found == host->d->spp.end())
        return;
    closesocket(*found);
    host->d->spp.erase(found);
#else
    Q_UNUSED(link);
#endif
}

uint32_t WifiHost::btRadioCallback(void *ctx) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    switch (host->d->bt_mode) {
    case Mode::Off:
        return 0;
    case Mode::Internal:
        return 2; // AEEBT_RADIO_IDLE: a radio exists, but nothing outside this process can reach it
    case Mode::Direct:
        return host->d->bt_enabled ? host->d->bt_radio : 0;
    }
    return 0;
}

const uint16_t *WifiHost::btNameCallback(void *ctx) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    QString name;
    switch (host->d->bt_mode) {
    case Mode::Off:
        return nullptr;
    case Mode::Internal:
        name = QStringLiteral("QuoinHLE");
        break;
    case Mode::Direct:
        if (!host->d->bt_enabled)
            return nullptr;
        name = host->d->bt_name;
        break;
    }
    QVector<char16_t> units(name.size() + 1);
    for (int i = 0; i < name.size(); ++i)
        units[i] = name.at(i).unicode();
    units[name.size()] = 0;
    host->d->bt_scratch.clear();
    host->d->bt_scratch.push_back(units);
    return reinterpret_cast<const uint16_t *>(host->d->bt_scratch.last().constData());
}

size_t WifiHost::btDevicesCallback(void *ctx, quoin_bt_device *devices, size_t cap) {
    auto *host = static_cast<WifiHost *>(ctx);
    QMutexLocker lock(&host->d->mutex);
    if (host->d->bt_mode != Mode::Direct || !host->d->bt_enabled)
        return 0;
    const int count = host->d->bt_devices.size();
    if (!devices || cap == 0)
        return count;
    host->d->bt_scratch.clear();
    const int filled = std::min<int>(count, static_cast<int>(cap));
    for (int i = 0; i < filled; ++i) {
        const Device &device = host->d->bt_devices.at(i);
        quoin_bt_device &out = devices[i];
        // The address is formatted for the page; the guest's ABI wants the six bytes, low byte
        // first, which is the reverse of the printed order.
        const QStringList parts = device.address.split(QLatin1Char(':'));
        for (int b = 0; b < 6; ++b)
            out.address[b] = static_cast<uint8_t>(parts.value(5 - b).toUInt(nullptr, 16));
        out.class_of_device = 0;
        out.paired = device.paired ? 1 : 0;
        out.connected = device.connected ? 1 : 0;
        QVector<char16_t> units(device.name.size() + 1);
        for (int c = 0; c < device.name.size(); ++c)
            units[c] = device.name.at(c).unicode();
        units[device.name.size()] = 0;
        host->d->bt_scratch.push_back(units);
        out.name = reinterpret_cast<const uint16_t *>(host->d->bt_scratch.last().constData());
    }
    return count;
}

void WifiHost::statisticsCallback(void *ctx, uint32_t *tx, uint32_t *rx) {
    Q_UNUSED(ctx);
    // The WLAN API counts frames, not bytes, and the frame counters are per PHY and reset with the
    // connection. The guest's `AEEWIFIStatistics` asks for bytes, so the honest answer is zero
    // until a counter this host can trust is wired in.
    if (tx)
        *tx = 0;
    if (rx)
        *rx = 0;
}
