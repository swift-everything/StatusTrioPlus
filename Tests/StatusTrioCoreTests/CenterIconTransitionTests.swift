import AppKit
import Combine
import XCTest
@testable import StatusTrioCore

@MainActor
final class CenterIconTransitionTests: XCTestCase {
    private let wifi: CenterState = .symbol(.init(
        source: .symbol(name: "wifi", variableValue: nil, fallback: nil), color: .primary, scale: 1))
    private let headphones: CenterState = .symbol(.init(
        source: .symbol(name: "headphones", variableValue: nil, fallback: nil), color: .bluetoothIcon, scale: 1))
    private let input: CenterState = .text(.init(text: "中", color: .primary, scale: 1))

    func testTransitionIsCenteredAndRestoresTheOrdinaryRenderKey() throws {
        let origin = IconSceneState(center: wifi)
        let animation = CenterIconTransition(from: origin, reduced: false)
        let first = try XCTUnwrap(animation.frame(to: headphones, elapsed: 0))
        XCTAssertEqual(first.layers, [.init(glyph: wifi)])
        let overlap = try XCTUnwrap(animation.frame(to: headphones, elapsed: 0.09))
        XCTAssertEqual(overlap.layers.map(\.glyph), [wifi, headphones])
        XCTAssertLessThan(overlap.layers[0].scale, 1)
        XCTAssertGreaterThan(overlap.layers[1].opacity, 0)
        XCTAssertLessThan(overlap.layers[1].opacity, 1)
        XCTAssertEqual(overlap.layers.reduce(0) { $0 + $1.opacity }, 1, accuracy: 0.001)
        let last = try XCTUnwrap(animation.frame(to: headphones, elapsed: 0.19))
        XCTAssertEqual(last.layers.map(\.glyph), [headphones])
        XCTAssertGreaterThan(last.layers[0].scale, 1)
        XCTAssertLessThan(last.layers[0].scale, 1.04)
        XCTAssertNil(animation.frame(to: headphones, elapsed: animation.duration))
        let back = CenterIconTransition(from: IconSceneState(center: headphones), reduced: false)
        let mixed = origin.displaying(back.frame(to: wifi, elapsed: 0.09))
        XCTAssertTrue(mixed.chromaticRegions.contains(.center))
        XCTAssertEqual(origin.displaying(back.frame(to: wifi, elapsed: back.duration)), origin)
    }

    func testInterruptedFramesResumeAtTheirVisibleStateAndStayBounded() {
        var scene = IconSceneState(center: wifi)
        for n in 0..<30 {
            let target = n.isMultiple(of: 2) ? headphones : input
            let transition = CenterIconTransition(from: scene, reduced: false)
            if n == 1 { XCTAssertEqual(transition.frame(to: target, elapsed: 0), scene.centerFrame) }
            scene = IconSceneState(center: target).displaying(transition.frame(to: target, elapsed: 0.08))
            XCTAssertLessThanOrEqual(scene.centerFrame?.layers.count ?? 0, 4)
        }
    }

    func testReduceMotionUsesOpacityOnlyAndSupportsEmptyCenters() throws {
        let animation = CenterIconTransition(from: .init(center: wifi), reduced: true)
        let middle = try XCTUnwrap(animation.frame(to: input, elapsed: animation.duration / 2))
        XCTAssertEqual(middle.layers.map(\.scale), [1, 1])
        XCTAssertEqual(middle.layers.map(\.opacity), [0.5, 0.5])
        XCTAssertEqual(animation.frame(to: nil, elapsed: 0.05)?.layers.count, 1)
        XCTAssertNil(animation.frame(to: nil, elapsed: 1))
    }

    func testRenderedPixelsChangeOnlyInCenterOnBothSurfaces() throws {
        let base = IconPresentationMapper.scene(
            inputs: .init(snapshot: PresentationFixtures.snapshot(), audioIcon: nil), configuration: .standard)
        let target = base.withNotice(headphones)
        let animation = CenterIconTransition(from: base, reduced: false)
        let middle = target.displaying(animation.frame(to: headphones, elapsed: 0.08))
        let env = StatusIconRenderEnvironment(size: 80, scale: 2, foreground: CGColor(gray: 1, alpha: 1),
                                               criticalColor: StatusIconRenderer.defaultCriticalColor)
        let outside = IconSceneRegion.all.subtracting(.center)
        func pixels(_ scene: IconSceneState, _ regions: IconSceneRegion) throws -> [UInt8] {
            try PixelBuffer(image: XCTUnwrap(StatusIconRenderer.render(
                scene: scene, environment: env, regions: regions))).bytes
        }
        XCTAssertEqual(try pixels(base, outside), try pixels(middle, outside))
        let blend = try pixels(middle, .center)
        XCTAssertNotEqual(blend, try pixels(base, .center))
        XCTAssertNotEqual(blend, try pixels(target, .center))
        XCTAssertTrue(blend.contains { $0 > 80 })
        let dock = try PixelBuffer(image: XCTUnwrap(DockIconRenderer.tileImage(
            scene: middle, backgroundStyle: .dark, pixelLength: 128)))
        let finalDock = try PixelBuffer(image: XCTUnwrap(DockIconRenderer.tileImage(
            scene: target, backgroundStyle: .dark, pixelLength: 128)))
        XCTAssertNotEqual(dock.bytes, finalDock.bytes)
    }

    func testFramesSettleAfterRapidChangesWithoutMappingPerTick() async throws {
        let initial = PresentationFixtures.snapshot()
        let settings = IconPresentationSettings(configuration: .standard, menuBarSize: 28, testsChargingEffect: true)
        var maps = 0
        let model = IconPresentationViewModel(
            snapshot: initial, settings: settings,
            snapshots: Just(initial).eraseToAnyPublisher(), preferences: Just(settings).eraseToAnyPublisher(),
            resolveInputs: { IconPresentationInputs(snapshot: $0, audioIcon: nil) },
            mapScene: { inputs, configuration, _, _ in
                maps += 1
                return IconSceneMapping(scene: IconPresentationMapper.scene(inputs: inputs, configuration: configuration))
            }
        )
        model.start()
        defer { model.stop() }
        let original = model.output
        var frames: [IconPresentationOutput] = []
        let token = model.displayFrames.sink { frames.append($0) }
        defer { token.cancel() }
        model.presentCenterNotice(headphones)
        try await Task.sleep(for: .milliseconds(55))
        model.presentCenterNotice(input)
        XCTAssertEqual(model.output.scene.center, input)
        let count = maps
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertEqual(maps, count)
        XCTAssertEqual(frames.last, model.output)
        XCTAssertTrue(frames.contains { $0.scene.centerFrame != nil })
        model.presentCenterNotice(nil)
        XCTAssertNotNil(frames.last?.scene.centerFrame)
        try await Task.sleep(for: .milliseconds(380))
        XCTAssertEqual(frames.last, original)
        XCTAssertTrue(frames.allSatisfy { $0.scene.footer == original.scene.footer && $0.scene.outerRing == original.scene.outerRing })
        let settled = frames.count
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(frames.count, settled)
    }
}
