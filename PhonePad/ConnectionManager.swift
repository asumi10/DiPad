import Foundation
import Network
import UIKit

struct DiscoveredPC: Identifiable, Hashable {
    let id: String
    let name: String
    let ip: String
    let port: Int
}

struct RemoteProfile: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let mode: String?
}

final class ConnectionManager: ObservableObject {
    @Published var discoveredPCs: [DiscoveredPC] = []
    @Published var isConnected = false
    @Published var connectedPCName = ""
    @Published var statusText = "Yakındaki bilgisayarlar taranıyor..."
    @Published var pingMs: Int = 0
    @Published var profiles: [RemoteProfile] = []
    @Published var activeProfileId: String = ""
    @Published var buttonLabels: [String: String] = [:]

    private var browser: NWBrowser?
    private var udpSocket: Int32 = -1
    private var wsTask: URLSessionWebSocketTask?
    private var pingTimer: Timer?
    private var scanTimer: Timer?
    private let hapticLight = UIImpactFeedbackGenerator(style: .light)
    private let hapticHeavy = UIImpactFeedbackGenerator(style: .heavy)

    init() {
        hapticLight.prepare()
        hapticHeavy.prepare()
    }

    func startDiscovery() {
        discoveredPCs.removeAll()
        statusText = "Ağdaki PhonePad bilgisayarları taranıyor..."
        startBonjour()
        startUDPBroadcast()
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.sendUDPDiscoveryPacket()
        }
    }

    func stopDiscovery() {
        browser?.cancel()
        browser = nil
        scanTimer?.invalidate()
        scanTimer = nil
        if udpSocket >= 0 {
            close(udpSocket)
            udpSocket = -1
        }
    }

    private func startBonjour() {
        let params = NWParameters.tcp
        let browser = NWBrowser(for: .bonjour(type: "_phonepad._tcp", domain: "local."), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                if case let .service(name, _, _, _) = result.endpoint {
                    self?.resolveEndpoint(result.endpoint, fallbackName: name)
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func resolveEndpoint(_ endpoint: NWEndpoint, fallbackName: String) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                if let remote = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(host, port) = remote {
                    let ip = "\(host)".components(separatedBy: "%").first ?? "\(host)"
                    DispatchQueue.main.async {
                        self?.addDiscoveredPC(DiscoveredPC(id: "\(ip):\(port)", name: fallbackName, ip: ip, port: Int(port.rawValue)))
                    }
                }
                conn.cancel()
            }
        }
        conn.start(queue: .global())
    }

    private func startUDPBroadcast() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return }
            var yes: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            self?.udpSocket = sock
            self?.sendUDPDiscoveryPacket()

            var buf = [UInt8](repeating: 0, count: 2048)
            while self?.udpSocket ?? -1 >= 0 {
                let n = recv(sock, &buf, buf.count, 0)
                if n > 0 {
                    let data = Data(buf[0..<n])
                    if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let svc = json["service"] as? String, svc == "PhonePad",
                       let name = json["name"] as? String,
                       let ip = json["ip"] as? String,
                       let port = json["port"] as? Int {
                        DispatchQueue.main.async {
                            self?.addDiscoveredPC(DiscoveredPC(id: "\(ip):\(port)", name: name, ip: ip, port: port))
                        }
                    }
                }
            }
        }
    }

    private func sendUDPDiscoveryPacket() {
        let sock = udpSocket
        guard sock >= 0 else { return }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(8766).bigEndian
        addr.sin_addr.s_addr = inet_addr("255.255.255.255")

        let msg = Array("PHONEPAD_DISCOVER".utf8)
        withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                _ = sendto(sock, msg, msg.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private func addDiscoveredPC(_ pc: DiscoveredPC) {
        if !discoveredPCs.contains(where: { $0.ip == pc.ip && $0.port == pc.port }) {
            discoveredPCs.append(pc)
            statusText = "\(discoveredPCs.count) bilgisayar bulundu"
        }
    }

    func connect(to pc: DiscoveredPC) {
        connectManual(ip: pc.ip, port: pc.port, name: pc.name)
    }

    func connectManual(ip: String, port: Int = 8765, name: String? = nil) {
        disconnect()
        let device = UIDevice.current.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "iPhone"
        guard let url = URL(string: "ws://\(ip):\(port)/ws?device=\(device)") else { return }
        connectedPCName = name ?? ip
        statusText = "\(connectedPCName) bağlanıyor..."

        let session = URLSession(configuration: .default)
        let task = session.webSocketTask(with: url)
        self.wsTask = task
        task.resume()
        receiveLoop()

        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.sendPing()
        }
    }

    func disconnect() {
        pingTimer?.invalidate()
        pingTimer = nil
        wsTask?.cancel(with: .goingAway, reason: nil)
        wsTask = nil
        isConnected = false
    }

    private func receiveLoop() {
        wsTask?.receive { [weak self] result in
            switch result {
            case .success(let message):
                if case let .string(text) = message,
                   let data = text.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let type = json["type"] as? String {
                    DispatchQueue.main.async {
                        self?.handleMessage(type: type, json: json)
                    }
                }
                self?.receiveLoop()
            case .failure:
                DispatchQueue.main.async {
                    self?.isConnected = false
                    self?.statusText = "Bağlantı kesildi"
                }
            }
        }
    }

    private func handleMessage(type: String, json: [String: Any]) {
        if type == "welcome" || type == "profile_updated" {
            isConnected = true
            stopDiscovery()
            if let pcName = json["pc_name"] as? String {
                connectedPCName = pcName
            }
            if let profsRaw = json["profiles"],
               let profsData = try? JSONSerialization.data(withJSONObject: profsRaw),
               let decoded = try? JSONDecoder().decode([RemoteProfile].self, from: profsData) {
                profiles = decoded
            }
            if let active = json["profile"] as? [String: Any] {
                activeProfileId = active["id"] as? String ?? ""
                if let btns = active["buttons"] as? [String: [String: Any]] {
                    var labels: [String: String] = [:]
                    for (k, v) in btns {
                        if let l = v["label"] as? String { labels[k] = l }
                    }
                    buttonLabels = labels
                }
            }
        } else if type == "pong", let t = json["t"] as? Double {
            let now = Date().timeIntervalSince1970 * 1000
            pingMs = max(1, Int(now - t))
        } else if type == "rumble" {
            let large = json["large"] as? Int ?? 0
            let small = json["small"] as? Int ?? 0
            if large > 50 { hapticHeavy.impactOccurred() }
            else if small > 30 { hapticLight.impactOccurred() }
        }
    }

    func sendState(buttons: [String: Bool], lt: Double, rt: Double, lx: Double, ly: Double, rx: Double, ry: Double) {
        let payload: [String: Any] = [
            "type": "state",
            "buttons": buttons,
            "lt": lt, "rt": rt,
            "lx": lx, "ly": ly,
            "rx": rx, "ry": ry
        ]
        sendJSON(payload)
    }

    func selectProfile(_ id: String) {
        sendJSON(["type": "select_profile", "id": id])
    }

    private func sendPing() {
        sendJSON(["type": "ping", "t": Date().timeIntervalSince1970 * 1000])
    }

    private func sendJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        wsTask?.send(.string(text)) { _ in }
    }
}
