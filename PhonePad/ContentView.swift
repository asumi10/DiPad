import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var conn = ConnectionManager()
    @State private var manualIP = ""

    var body: some View {
        if conn.isConnected {
            GamepadView(conn: conn)
                .ignoresSafeArea()
        } else {
            NavigationView {
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text("🎮 PhonePad")
                            .font(.largeTitle.bold())
                        Text(conn.statusText)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 16)

                    List {
                        Section("Ağdaki Bilgisayarlar") {
                            if conn.discoveredPCs.isEmpty {
                                HStack {
                                    ProgressView()
                                    Text("Same Wi-Fi ağında PhonePad aranıyor...")
                                        .foregroundColor(.secondary)
                                        .padding(.leading, 8)
                                }
                            } else {
                                ForEach(conn.discoveredPCs) { pc in
                                    Button {
                                        conn.connect(to: pc)
                                    } label: {
                                        HStack {
                                            Image(systemName: "desktopcomputer")
                                                .foregroundColor(.green)
                                            VStack(alignment: .leading) {
                                                Text(pc.name).font(.headline)
                                                Text("\(pc.ip):\(pc.port)")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            Text("Bağlan")
                                                .font(.caption.bold())
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(Color.green.opacity(0.2))
                                                .cornerRadius(8)
                                        }
                                    }
                                }
                            }
                        }

                        Section("Manuel IP ile Bağlan") {
                            HStack {
                                TextField("Örn: 192.168.1.35", text: $manualIP)
                                    .keyboardType(.decimalPad)
                                Button("Bağlan") {
                                    if !manualIP.isEmpty {
                                        conn.connectManual(ip: manualIP.trimmingCharacters(in: .whitespaces))
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                            }
                        }
                    }
                    .refreshable {
                        conn.startDiscovery()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Yenile") { conn.startDiscovery() }
                    }
                }
            }
            .onAppear { conn.startDiscovery() }
            .onDisappear { conn.stopDiscovery() }
        }
    }
}

struct GamepadView: View {
    @ObservedObject var conn: ConnectionManager
    @State private var buttons: [String: Bool] = [:]
    @State private var lx: Double = 0
    @State private var ly: Double = 0
    @State private var rx: Double = 0
    @State private var ry: Double = 0

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.06, blue: 0.10).ignoresSafeArea()

            VStack(spacing: 8) {
                // Top Bar
                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text(conn.connectedPCName).font(.caption.bold())
                        Text("\(conn.pingMs) ms").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Picker("Profil", selection: Binding(
                        get: { conn.activeProfileId },
                        set: { conn.selectProfile($0) }
                    )) {
                        ForEach(conn.profiles) { prof in
                            Text(prof.name).tag(prof.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(.green)

                    Button("Çık") { conn.disconnect() }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.25))
                        .cornerRadius(8)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                // Main Gamepad Grid
                HStack(spacing: 12) {
                    // LEFT SIDE
                    VStack {
                        HStack(spacing: 10) {
                            PadButton(title: "LT", width: 84, height: 38, onPress: { setBtn("LT", $0) })
                            PadButton(title: "LB", width: 84, height: 34, onPress: { setBtn("LB", $0) })
                        }
                        Spacer()
                        HStack(spacing: 14) {
                            VirtualStick { x, y in
                                lx = x; ly = y; push()
                            }
                            DPadView(onPress: setBtn)
                        }
                        Spacer()
                    }

                    // CENTER
                    VStack(spacing: 14) {
                        HStack(spacing: 8) {
                            PadButton(title: "VIEW", width: 54, height: 32, onPress: { setBtn("BACK", $0) })
                            PadButton(title: "MENU", width: 54, height: 32, onPress: { setBtn("START", $0) })
                        }
                        PadButton(title: "XBOX", width: 48, height: 48, isCircle: true, accent: .green, onPress: { setBtn("GUIDE", $0) })
                        HStack(spacing: 10) {
                            PadButton(title: "L3", width: 44, height: 28, onPress: { setBtn("L3", $0) })
                            PadButton(title: "R3", width: 44, height: 28, onPress: { setBtn("R3", $0) })
                        }
                    }

                    // RIGHT SIDE
                    VStack {
                        HStack(spacing: 10) {
                            PadButton(title: "RB", width: 84, height: 34, onPress: { setBtn("RB", $0) })
                            PadButton(title: "RT", width: 84, height: 38, onPress: { setBtn("RT", $0) })
                        }
                        Spacer()
                        HStack(spacing: 14) {
                            ABXYView(labels: conn.buttonLabels, onPress: setBtn)
                            VirtualStick { x, y in
                                rx = x; ry = y; push()
                            }
                        }
                        Spacer()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }

    private func setBtn(_ id: String, _ down: Bool) {
        buttons[id] = down
        push()
    }

    private func push() {
        let lt = (buttons["LT"] ?? false) ? 1.0 : 0.0
        let rt = (buttons["RT"] ?? false) ? 1.0 : 0.0
        conn.sendState(buttons: buttons, lt: lt, rt: rt, lx: lx, ly: ly, rx: rx, ry: ry)
    }
}

struct PadButton: View {
    let title: String
    var sub: String = ""
    var width: CGFloat = 52
    var height: CGFloat = 52
    var isCircle: Bool = false
    var accent: Color = .gray
    let onPress: (Bool) -> Void

    @State private var isDown = false

    var body: some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 13, weight: .bold))
            if !sub.isEmpty {
                Text(sub).font(.system(size: 8)).lineLimit(1)
            }
        }
        .frame(width: width, height: height)
        .background(isDown ? Color.green : Color.white.opacity(0.10))
        .foregroundColor(isDown ? .black : .white)
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12)))
        .overlay(
            (isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12)))
                .stroke(accent.opacity(0.7), lineWidth: 1.5)
        )
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isDown {
                        isDown = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onPress(true)
                    }
                }
                .onEnded { _ in
                    isDown = false
                    onPress(false)
                }
        )
    }
}

struct AnyShape: Shape {
    private let _path: (CGRect) -> Path
    init<S: Shape>(_ shape: S) { _path = { rect in shape.path(in: rect) } }
    func path(in rect: CGRect) -> Path { _path(rect) }
}

struct DPadView: View {
    let onPress: (String, Bool) -> Void
    var body: some View {
        VStack(spacing: 4) {
            PadButton(title: "▲", width: 38, height: 38) { onPress("DPAD_UP", $0) }
            HStack(spacing: 4) {
                PadButton(title: "◀", width: 38, height: 38) { onPress("DPAD_LEFT", $0) }
                Color.clear.frame(width: 38, height: 38)
                PadButton(title: "▶", width: 38, height: 38) { onPress("DPAD_RIGHT", $0) }
            }
            PadButton(title: "▼", width: 38, height: 38) { onPress("DPAD_DOWN", $0) }
        }
    }
}

struct ABXYView: View {
    let labels: [String: String]
    let onPress: (String, Bool) -> Void

    private func sub(_ k: String) -> String {
        guard let l = labels[k], l.contains("·") else { return "" }
        return l.components(separatedBy: "·").last?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    var body: some View {
        VStack(spacing: 4) {
            PadButton(title: "Y", sub: sub("Y"), width: 46, height: 46, isCircle: true, accent: .yellow) { onPress("Y", $0) }
            HStack(spacing: 4) {
                PadButton(title: "X", sub: sub("X"), width: 46, height: 46, isCircle: true, accent: .blue) { onPress("X", $0) }
                Color.clear.frame(width: 46, height: 46)
                PadButton(title: "B", sub: sub("B"), width: 46, height: 46, isCircle: true, accent: .red) { onPress("B", $0) }
            }
            PadButton(title: "A", sub: sub("A"), width: 46, height: 46, isCircle: true, accent: .green) { onPress("A", $0) }
        }
    }
}

struct VirtualStick: View {
    let onChange: (Double, Double) -> Void
    @State private var offset: CGSize = .zero
    private let maxR: CGFloat = 42

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 120, height: 120)
                .overlay(Circle().stroke(Color.gray.opacity(0.5), lineWidth: 2))
            Circle()
                .fill(Color.gray.opacity(0.7))
                .frame(width: 52, height: 52)
                .offset(offset)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    let dx = val.translation.width
                    let dy = val.translation.height
                    let dist = hypot(dx, dy)
                    let clamped = dist > maxR ? maxR / dist : 1.0
                    let cx = dx * clamped
                    let cy = dy * clamped
                    offset = CGSize(width: cx, height: cy)
                    onChange(Double(cx / maxR), Double(-cy / maxR))
                }
                .onEnded { _ in
                    offset = .zero
                    onChange(0, 0)
                }
        )
    }
}
