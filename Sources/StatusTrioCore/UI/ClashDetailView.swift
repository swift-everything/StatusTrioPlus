import AppKit
import SwiftUI

extension ClashMode {
    var label: LocalizationKey {
        switch self {
        case .rule: .clashRule
        case .global: .clashGlobal
        case .direct: .clashDirect
        }
    }
}

struct ClashSummaryView: View {
    @ObservedObject var model: ClashPanelModel
    @ObservedObject var settings: SettingsStore
    let state: PanelSummaryState
    let status: VPNStatus
    let open: () -> Void
    let setPower: (Bool) -> Void
    @EnvironmentObject private var localization: Localization
    @Environment(\.statusPanelBoldTextEnabled) private var bold

    var body: some View {
        if let info = model.overview, state.vpnPower == nil, status.serviceName == nil,
           (status.proxy == nil || info.systemProxy), (!status.isTunnelConnected || info.tun) {
            let node = info.summaryNode(order: settings.clashGroupOrder)
            HStack(spacing: PanelSummaryActionMetrics.actionSpacing) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(info.systemProxy || info.tun ? Color.orange : Color.secondary)
                            .frame(width: PanelSummaryActionMetrics.hitTarget, height: PanelSummaryActionMetrics.hitTarget)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Clash Verge").font(.headline.weight(bold ? .semibold : .regular))
                            HStack(spacing: 4) {
                                Text(localization.string(info.mode.label)).fixedSize()
                                if !info.systemProxy && !info.tun {
                                    Text("· " + localization.string(.quickActionsStatusOff))
                                } else if let node {
                                    Text("· " + node).lineLimit(1).truncationMode(.middle)
                                    if let delay = model.delays[node] ?? info.proxies[node]?.delay,
                                       delay > 0 || model.delays[node] != nil {
                                        Text(delay > 0 ? "· \(delay) ms" : "· " + localization.string(.clashTimeout))
                                            .monospacedDigit().fixedSize()
                                    }
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.panelHover)
                .help("127.0.0.1:" + String(info.port))
                .accessibilityIdentifier("clash.summary")

                if let node, info.proxies[node]?.supportsDelay == true {
                    delayButton(node)
                }
                Button(action: open) {
                    disclosure
                }
                .buttonStyle(PanelHoverButtonStyle(washInset: 0))
                .accessibilityHidden(true)
            }
        } else {
            HStack(spacing: PanelSummaryActionMetrics.actionSpacing) {
                VPNStatusView(state: state, onSetPower: setPower)
                if model.overview != nil {
                    Button(action: open) {
                        disclosure
                    }
                    .buttonStyle(.panelHover).help("Clash Verge").accessibilityLabel("Clash Verge")
                }
            }
        }
    }

    private var disclosure: some View {
        PanelActionGlyph(systemName: "chevron.forward", font: .caption.weight(.semibold),
                         size: PanelSummaryActionMetrics.actionSlot)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
    }

    private func delayButton(_ node: String) -> some View {
        Button { model.testSummary(order: settings.clashGroupOrder) } label: {
            ZStack {
                if model.testing.contains(node) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "speedometer").font(.system(size: 15))
                }
            }
            .frame(width: PanelSummaryActionMetrics.actionSlot, height: PanelSummaryActionMetrics.actionSlot)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy || !model.testing.isEmpty)
        .help(localization.string(.clashTest) + " · " + node)
        .accessibilityLabel(localization.string(.clashTest))
        .accessibilityValue(node)
        .accessibilityIdentifier("clash.summary.delay")
    }
}

struct ClashDetailView: View {
    @ObservedObject var model: ClashPanelModel
    @ObservedObject var settings: SettingsStore
    let onBack: () -> Void
    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var modeSelection
    @State private var closeID: String?

    private func label(_ key: LocalizationKey) -> String { localization.string(key) }

    private var motion: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.19)
    }

    private var title: String {
        switch model.page {
        case .home: "Clash Verge"
        case .group(let group): group
        case .connections: label(.clashConnections)
        case .rules: label(.clashRules)
        case .providers: label(.clashProviders)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let error = model.error {
                Label(label(error), systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let info = model.overview {
                VStack(alignment: .leading, spacing: 12) {
                    switch model.page {
                    case .home: home(info)
                    case .group(let name): group(name, info: info)
                    case .connections: connections
                    case .rules: rules
                    case .providers: providers
                    }
                }
                .modifier(ClashPageEntrance(isBack: model.page == .home))
                .id(model.page)
                .transition(.identity)
            } else if !model.busy {
                Button(label(.clashOpen)) { VergeControl.open() }
            }
        }
        // Swap the header and content together. An animated parent retains the
        // old page over the new one on translucent panel backgrounds.
        .animation(nil, value: model.page)
        .onChange(of: model.page) { _ in closeID = nil }
        .onChange(of: model.visible) { _ in closeID = nil }
    }

    private var header: some View {
        NavigationBackRow(accessibilityLabel: label(.commonBack), title: title, action: {
            if model.page == .home { onBack() } else { model.go(.home) }
        }) {
            HStack(spacing: 4) {
                if model.busy {
                    ProgressView().controlSize(.small).frame(width: 24)
                } else {
                    Button { closeID = nil; model.refresh() } label: {
                        PanelActionGlyph(systemName: "arrow.clockwise", size: 24)
                    }
                    .buttonStyle(.panelHover).help(label(.clashRefresh)).accessibilityLabel(label(.clashRefresh))
                }
                if model.page != .home {
                    Button { VergeControl.open() } label: {
                        PanelActionGlyph(systemName: "arrow.up.forward.app", size: 24)
                    }
                    .buttonStyle(.panelHover).help(label(.clashOpen)).accessibilityLabel(label(.clashOpen))
                }
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder private func home(_ v: ClashOverview) -> some View {
        HStack(spacing: 12) {
            control(.systemProxy, label(.vpnSubtitleSystemProxy), v)
            Divider().frame(height: 16)
            control(.tun, "TUN", v)
        }
        .controlSize(.small).disabled(model.busy)
        HStack(spacing: 2) {
            ForEach(ClashMode.allCases, id: \.self) { mode in
                let selected = v.mode == mode
                Button { model.setMode(mode) } label: {
                    Text(label(mode.label))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PanelHoverButtonStyle(cornerRadius: 6, washInset: 0))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            HStack(spacing: 2) {
                ForEach(ClashMode.allCases, id: \.self) { mode in
                    Color.clear.frame(maxWidth: .infinity)
                        .overlay {
                            if v.mode == mode {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.accentColor)
                                    .matchedGeometryEffect(id: "mode", in: modeSelection)
                            }
                        }
                }
            }
        }
        .padding(3)
        .background(controlSurface(radius: 9))
        .animation(motion, value: v.mode)
        .disabled(model.busy)
        .accessibilityIdentifier("clash.mode")

        ClashRateView(client: model.client, active: model.visible)
        HStack(spacing: 8) {
            shortcut(.connections, .clashConnections, "point.3.connected.trianglepath.dotted")
            shortcut(.rules, .clashRules, "list.bullet.rectangle")
            shortcut(.providers, .clashProviders, "shippingbox")
        }
        .disabled(model.busy)
        Divider()
        let groups = v.visibleGroups(order: settings.clashGroupOrder, limit: settings.clashGroupLimit)
        if !groups.isEmpty {
            HStack {
                Text(label(.clashGroups)).font(.headline)
                Spacer()
                testButton(groups)
            }
        }
        VStack(spacing: 0) {
            ForEach(groups, id: \.self) { name in
                Button { model.go(.group(name)) } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).lineLimit(1)
                            Text(v.proxies[name]?.now ?? "—")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        latency(name, info: v)
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.panelHover).disabled(model.busy)
                if name != groups.last { Divider() }
            }
        }
        .animation(motion, value: groups)
        Button { VergeControl.open() } label: {
            Label(label(.clashOpen), systemImage: "arrow.up.forward.app")
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PanelHoverButtonStyle(washInset: 0))
        .accessibilityIdentifier("clash.open")
    }

    private func controlSurface(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let highContrast = contrast == .increased
        return shape.fill(.primary.opacity(highContrast ? 0.16 : 0.09))
            .overlay(shape.strokeBorder(.primary.opacity(highContrast ? 0.50 : 0.20), lineWidth: 1))
    }

    private func control(_ option: VergeControl, _ name: String, _ info: ClashOverview) -> some View {
        HStack(spacing: 4) {
            Text(name).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Toggle(name, isOn: Binding(get: { option.value(info) },
                                       set: { model.switchVerge(option, to: $0) }))
                .labelsHidden().toggleStyle(.switch)
        }
    }

    private func shortcut(_ page: ClashPage, _ key: LocalizationKey, _ icon: String) -> some View {
        Button { model.go(page) } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).font(.system(size: 15))
                Text(label(key)).font(.caption).lineLimit(1).minimumScaleFactor(0.78)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(controlSurface(radius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(ClashShortcutStyle()).help(label(key))
    }

    private func testButton(_ names: [String]) -> some View {
        Button {
            model.test(names)
        } label: {
            Label(model.testing.isEmpty ? label(names.count == 1 ? .clashTest : .clashTestAll) : String(model.testing.count),
                  systemImage: "speedometer")
        }
        .controlSize(.small)
        .disabled(!model.testing.isEmpty || model.busy || names.isEmpty)
    }

    @ViewBuilder private func latency(_ name: String, info: ClashOverview) -> some View {
        let selected = info.selection(in: name) ?? name
        if model.testing.contains(name) {
            ProgressView().controlSize(.mini)
        } else if let delay = model.delays[name] ?? model.delays[selected] ?? info.proxies[selected]?.delay {
            Text(delay > 0 ? "\(delay) ms" : label(.clashTimeout))
                .font(.caption.monospacedDigit())
                .foregroundStyle(delay <= 0 ? Color.secondary : (delay < 150 ? .green : .orange))
                .fixedSize()
        }
    }

    @ViewBuilder private func group(_ name: String, info: ClashOverview) -> some View {
        if let proxy = info.proxies[name] {
            let nodes = (proxy.all ?? []).filter { matches($0) }
            HStack {
                search
                testButton(nodes)
            }
            if !proxy.selectable { Text(proxy.type).font(.caption).foregroundStyle(.secondary) }
            pager(nodes.count)
            VStack(spacing: 0) {
                ForEach(slice(nodes), id: \.self) { node in
                    HStack(spacing: 8) {
                        Button { model.select(node, group: name) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark").font(.caption.bold())
                                    .foregroundStyle(Color.accentColor).opacity(proxy.now == node ? 1 : 0)
                                    .scaleEffect(proxy.now == node || reduceMotion ? 1 : 0.6)
                                    .animation(motion, value: proxy.now)
                                Text(node).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.panelHover).disabled(model.busy || !proxy.selectable)
                        .help(node)
                        Button { model.test([node]) } label: {
                            HStack(spacing: 4) {
                                latency(node, info: info)
                                PanelActionGlyph(systemName: "speedometer", size: 24)
                            }
                        }
                        .buttonStyle(.panelHover).disabled(!model.testing.isEmpty || model.busy)
                        .help(label(.clashTest)).accessibilityLabel(label(.clashTest))
                    }
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
    }

    private var connections: some View {
        let items = model.connections.filter {
            matches($0.destination) || matches($0.metadata.process ?? "") || matches($0.chains?.first ?? "")
        }
        return VStack(alignment: .leading, spacing: 8) {
            search
            pager(items.count)
            ForEach(slice(items)) { item in
                HStack(spacing: 8) {
                    pair(item.destination, [item.metadata.process, item.chains?.first].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    Spacer(minLength: 0)
                    if closeID == item.id {
                        Button(label(.commonCancel)) { closeID = nil }.controlSize(.small)
                        Button(role: .destructive) {
                            closeID = nil
                            model.disconnect(item.id)
                        } label: { Image(systemName: "trash") }
                        .controlSize(.small).help(label(.clashClose)).accessibilityLabel(label(.clashClose))
                    } else {
                        Button { closeID = item.id } label: { PanelActionGlyph(systemName: "xmark", size: 24) }
                            .buttonStyle(.panelHover).help(label(.clashClose)).accessibilityLabel(label(.clashClose))
                    }
                }
                .disabled(model.busy)
                Divider()
            }
        }
    }

    private var rules: some View {
        let items = model.query.isEmpty ? model.rules : model.rules.filter {
            matches($0.type) || matches($0.payload) || matches($0.proxy)
        }
        return VStack(alignment: .leading, spacing: 8) {
            search
            pager(items.count)
            ForEach(slice(items)) { item in
                pair(item.payload.isEmpty ? item.type : item.payload, "\(item.index + 1) · \(item.type) → \(item.proxy)")
                Divider()
            }
        }
    }

    private var providers: some View {
        VStack(alignment: .leading, spacing: 8) {
            pager(model.providers.count)
            ForEach(slice(model.providers)) { provider in
                HStack {
                    let kind = provider.kind == "Compatible" ? label(.clashBuiltIn) : provider.kind
                    pair(provider.id, "\(kind) · \(provider.count)")
                    Spacer()
                    if provider.updatable {
                        Button(label(.clashUpdate)) { model.update(provider) }
                            .controlSize(.small).disabled(model.busy)
                    }
                }
                Divider()
            }
        }
    }

    private func pair(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).truncationMode(.middle).help(name)
            if !value.isEmpty { Text(value).font(.caption).foregroundStyle(.secondary).help(value) }
        }.lineLimit(1)
    }

    private var search: some View {
        TextField(label(.clashSearch), text: $model.query)
            .textFieldStyle(.roundedBorder)
    }

    private func matches(_ value: String) -> Bool {
        model.query.isEmpty || value.localizedStandardContains(model.query)
    }

    private let pageSize = 10
    private func slice<T>(_ items: [T]) -> ArraySlice<T> {
        items.dropFirst(model.offset).prefix(pageSize)
    }

    @ViewBuilder private func pager(_ count: Int) -> some View {
        if count == 0 && !model.busy {
            Text(label(.clashEmpty)).font(.caption).foregroundStyle(.secondary)
        } else if count > pageSize || model.offset > 0 {
            HStack {
                Text("\(model.offset + 1)–\(min(count, model.offset + pageSize)) / \(count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button { model.offset = max(0, model.offset - pageSize) } label: { Image(systemName: "chevron.backward") }
                    .disabled(model.offset == 0).accessibilityLabel(label(.commonBack))
                Button { model.offset += pageSize } label: { Image(systemName: "chevron.forward") }
                    .disabled(model.offset + pageSize >= count).accessibilityLabel(label(.guideNext))
            }.controlSize(.small)
        }
    }
}

/// Only the newly mounted body moves. The header and panel size are independent.
private struct ClashPageEntrance: ViewModifier {
    let isBack: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @State private var arrived = false

    func body(content: Content) -> some View {
        let resting = reduceMotion || arrived
        let travel: CGFloat = isBack == (direction == .leftToRight) ? -10 : 10
        content
            .offset(x: resting ? 0 : travel)
            .opacity(resting ? 1 : 0.55)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: arrived)
            .onAppear { arrived = true }
    }
}

private struct ClashShortcutStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .panelHoverHighlight(cornerRadius: 10, washInset: 0)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct ClashRateView: View {
    let client: ClashClient
    let active: Bool
    @State private var rate: ClashRate?

    var body: some View {
        HStack(spacing: 12) {
            Label(speed(rate?.up), systemImage: "arrow.up").foregroundStyle(.secondary)
            Spacer()
            Label(speed(rate?.down), systemImage: "arrow.down").foregroundStyle(Color.accentColor)
        }
        .font(.caption.monospacedDigit())
        .task(id: active) {
            rate = nil
            guard active else { return }
            while !Task.isCancelled {
                let next = try? await client.traffic()
                guard !Task.isCancelled else { return }
                if next != rate { rate = next }
                do { try await Task.sleep(for: .milliseconds(next == nil ? 3000 : 250)) } catch { return }
            }
        }
    }

    private func speed(_ bytes: Int64?) -> String {
        guard let bytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + "/s"
    }
}
