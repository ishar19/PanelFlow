import SwiftUI
import AppKit

/// Animated camera stage supporting Panel Spotlight, Panel Focus, and Normal Full-Page reading
/// (with Two-Page Spread, Pinch/Double-Click Zoom & Pan, Up Next prompt, and Zen Mode).
struct ComicStageView: View {
    @ObservedObject var vm: ComicReaderViewModel

    @State private var kenBurnsScale: CGFloat = 1.0
    @State private var dragStartNorm: CGPoint? = nil
    @State private var dragCurrentNorm: CGPoint? = nil
    @State private var panStartOffset: CGSize = .zero
    @State private var pinchStartZoom: CGFloat = 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.047, green: 0.050, blue: 0.063)
                    .ignoresSafeArea()

                if let page = vm.currentPage,
                   let nsImage = PageImageCache.shared.fullImage(for: page.imageURL) {
                    if vm.isFitWidthActive {
                        fitWidthScrollCanvas(page: page, nsImage: nsImage, viewport: geo.size)
                            .id(page.id)
                            .transition(pageTransition)
                    } else if let secondPage = vm.secondarySpreadPage,
                              let secondImage = PageImageCache.shared.fullImage(for: secondPage.imageURL) {
                        twoPageSpreadCanvas(
                            first: page,
                            firstImage: nsImage,
                            second: secondPage,
                            secondImage: secondImage,
                            viewport: geo.size
                        )
                        .id("\(page.id)-\(secondPage.id)")
                        .transition(pageTransition)
                    } else {
                        pageCanvas(page: page, nsImage: nsImage, viewport: geo.size)
                            .id(page.id)
                            .transition(pageTransition)
                    }
                } else {
                    ProgressView("Loading page…")
                        .tint(.orange)
                }

                // Click zones when not editing panels, not in scrollable Fit Width mode, and not zoomed-in panning
                if !vm.isEditingPanels && !vm.isFitWidthActive && vm.zoomScale <= 1.02 {
                    HStack(spacing: 0) {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: max(54, geo.size.width * 0.18))
                            .onTapGesture(count: 2) {
                                withAnimation(.easeOut(duration: 0.2)) { vm.toggleDoubleClickZoom() }
                            }
                            .onTapGesture(count: 1) {
                                vm.previousPanel()
                            }

                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                withAnimation(.easeOut(duration: 0.2)) { vm.toggleDoubleClickZoom() }
                            }
                            .onTapGesture(count: 1) {
                                vm.nextPanel()
                            }
                    }
                }

                // Optional clean OCR caption pill (toggled with C)
                if vm.showCaptions,
                   !vm.isEditingPanels,
                   !vm.cursor.isEstablishingShot,
                   let panel = vm.currentPanel,
                   !panel.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack {
                        Spacer()
                        Text(panel.ocrText)
                            .font(.system(size: 13.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.95))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                            .padding(.horizontal, 40)
                            .padding(.bottom, 16)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Floating Zoom Reset badge when zoomed in Normal Mode
                if vm.isNormalMode && vm.zoomScale > 1.04 {
                    VStack {
                        Spacer()
                        HStack {
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) { vm.resetZoom() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 11))
                                    Text("\(Int(round(vm.zoomScale * 100)))% · Reset")
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, 18)
                            .padding(.bottom, 16)
                            Spacer()
                        }
                    }
                    .transition(.opacity)
                }

                // Floating "Up Next" card at end of an issue when part of a Library folder
                if vm.isAtEndOfComic && !vm.isEditingPanels, let nextIssue = vm.nextLibraryIssue {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("UP NEXT")
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .tracking(0.8)
                                        .foregroundStyle(.orange)
                                    Text(nextIssue.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .frame(maxWidth: 220, alignment: .leading)
                                }

                                Button {
                                    vm.openNextIssue()
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("Next Issue")
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Image(systemName: "arrow.right")
                                            .font(.system(size: 10.5, weight: .bold))
                                    }
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Color.orange, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                            .padding(.trailing, 18)
                            .padding(.bottom, 16)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                // Zen Mode restore pill when chrome is hidden
                if vm.isChromeHidden {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    vm.isChromeHidden = false
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "eye")
                                        .font(.system(size: 11))
                                    Text("Show Controls (H)")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(.white.opacity(0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.55), in: Capsule())
                                .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 12)
                            .padding(.trailing, 14)
                        }
                        Spacer()
                    }
                }

                // Edit mode helper banner
                if vm.isEditingPanels {
                    VStack {
                        HStack(spacing: 10) {
                            Image(systemName: "rectangle.dashed.badge.record")
                                .foregroundStyle(.orange)
                            Text("Panel Editor — Click a panel to focus, drag anywhere to add a panel, or click × to remove.")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white)
                            Spacer()
                            Button("Done") {
                                vm.isEditingPanels = false
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.84), in: Capsule())
                        .overlay(Capsule().strokeBorder(.orange.opacity(0.45), lineWidth: 1))
                        .padding(.top, 12)
                        .padding(.horizontal, 20)
                        Spacer()
                    }
                }
            }
            .clipped()
            .background(
                ScrollWheelPanMonitor(
                    onScroll: { dx, dy, isCommandHeld in
                        guard vm.isNormalMode, !vm.isEditingPanels else { return false }
                        if isCommandHeld {
                            let nextZoom = min(3.5, max(1.0, vm.zoomScale + dy * 0.008))
                            vm.zoomScale = nextZoom
                            if !vm.isFitWidthActive {
                                vm.panOffset = clampedPan(vm.panOffset, zoom: nextZoom, viewport: geo.size)
                                panStartOffset = vm.panOffset
                            }
                            return true
                        }
                        // In Fit Width mode, let the native macOS ScrollView handle inertial scrolling!
                        if vm.isFitWidthActive { return false }
                        guard vm.zoomScale > 1.02 else { return false }
                        let proposed = CGSize(
                            width: vm.panOffset.width + dx,
                            height: vm.panOffset.height + dy
                        )
                        let clamped = clampedPan(proposed, zoom: vm.zoomScale, viewport: geo.size)
                        vm.panOffset = clamped
                        panStartOffset = clamped
                        return true
                    }
                )
            )
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        guard vm.isNormalMode, !vm.isEditingPanels else { return }
                        let target = min(3.5, max(1.0, pinchStartZoom * value.magnification))
                        vm.zoomScale = target
                        vm.panOffset = clampedPan(vm.panOffset, zoom: target, viewport: geo.size)
                        panStartOffset = vm.panOffset
                    }
                    .onEnded { _ in
                        pinchStartZoom = vm.zoomScale
                        if vm.zoomScale <= 1.04 {
                            withAnimation(.easeOut(duration: 0.15)) { vm.resetZoom() }
                            pinchStartZoom = 1.0
                        }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        guard vm.isNormalMode, !vm.isEditingPanels, !vm.isFitWidthActive, vm.zoomScale > 1.02 else { return }
                        let proposed = CGSize(
                            width: panStartOffset.width + value.translation.width,
                            height: panStartOffset.height + value.translation.height
                        )
                        vm.panOffset = clampedPan(proposed, zoom: vm.zoomScale, viewport: geo.size)
                    }
                    .onEnded { _ in
                        panStartOffset = vm.panOffset
                    }
            )
            .onChange(of: vm.cursor) { _, _ in
                panStartOffset = .zero
                pinchStartZoom = 1.0
                restartKenBurns()
            }
            .onChange(of: vm.zoomScale) { _, newZoom in
                if newZoom <= 1.01 {
                    panStartOffset = .zero
                    pinchStartZoom = 1.0
                } else {
                    pinchStartZoom = newZoom
                    let clamped = clampedPan(vm.panOffset, zoom: newZoom, viewport: geo.size)
                    if clamped != vm.panOffset {
                        vm.panOffset = clamped
                    }
                    panStartOffset = clamped
                }
            }
            .onChange(of: vm.panOffset) { _, newPan in
                guard vm.isNormalMode, vm.zoomScale > 1.02 else { return }
                let clamped = clampedPan(newPan, zoom: vm.zoomScale, viewport: geo.size)
                if abs(clamped.width - newPan.width) > 0.5 || abs(clamped.height - newPan.height) > 0.5 {
                    vm.panOffset = clamped
                    panStartOffset = clamped
                }
            }
            .onChange(of: vm.kenBurnsEnabled) { _, _ in
                restartKenBurns()
            }
            .onChange(of: vm.isEditingPanels) { _, _ in
                restartKenBurns()
            }
            .onAppear {
                restartKenBurns()
            }
        }
    }

    private var pageTransition: AnyTransition {
        switch vm.transitionStyle {
        case .cinematicPan:
            return .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.985)),
                removal: .opacity
            )
        case .smoothFade:
            return .opacity
        case .snappy:
            return .identity
        }
    }

    private func fittedPageSize(for imageSize: CGSize, in viewport: CGSize) -> CGSize {
        let padW = max(100, viewport.width - 28)
        let padH = max(100, viewport.height - 28)
        let imgAspect = max(0.1, imageSize.width / max(1, imageSize.height))
        let viewAspect = padW / padH
        if imgAspect > viewAspect {
            return CGSize(width: padW, height: padW / imgAspect)
        } else {
            return CGSize(width: padH * imgAspect, height: padH)
        }
    }

    /// Computes exact unzoomed content dimensions (single page or two-page spread) to clamp scrolled pan cleanly.
    private func activeContentSize(in viewport: CGSize) -> CGSize {
        guard let page = vm.currentPage else { return viewport }
        if let second = vm.secondarySpreadPage {
            let a1 = max(0.2, page.aspectRatio)
            let a2 = max(0.2, second.aspectRatio)
            let combined = a1 + a2
            let padW = max(160, viewport.width - 36)
            let padH = max(120, viewport.height - 28)
            let h = min(padH, padW / combined)
            return CGSize(width: h * combined + 2, height: h)
        }
        return fittedPageSize(for: page.pixelSize, in: viewport)
    }

    private func clampedPan(_ proposed: CGSize, zoom: CGFloat, viewport: CGSize) -> CGSize {
        guard zoom > 1.01 else { return .zero }
        let content = activeContentSize(in: viewport)
        let scaledW = content.width * zoom
        let scaledH = content.height * zoom
        let maxX = scaledW > viewport.width ? (scaledW - viewport.width) * 0.5 + 24 : 0
        let maxY = scaledH > viewport.height ? (scaledH - viewport.height) * 0.5 + 24 : 0
        return CGSize(
            width: min(maxX, max(-maxX, proposed.width)),
            height: min(maxY, max(-maxY, proposed.height))
        )
    }

    /// Fixed-width scrollable reading canvas: fills the screen width so lettering is large and crisp,
    /// starting cleanly at the top of each page with native macOS inertial vertical scrolling.
    @ViewBuilder
    private func fitWidthScrollCanvas(page: ComicPage, nsImage: NSImage, viewport: CGSize) -> some View {
        let imgAspect = max(0.1, nsImage.size.width / max(1, nsImage.size.height))
        let baseWidth = max(320, viewport.width - 36)
        let drawWidth = baseWidth * vm.zoomScale
        let drawHeight = drawWidth / imgAspect
        let axes: Axis.Set = vm.zoomScale > 1.02 ? [.horizontal, .vertical] : [.vertical]

        ScrollView(axes, showsIndicators: true) {
            VStack(spacing: 0) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .frame(width: drawWidth, height: drawHeight)
                    .shadow(color: .black.opacity(0.55), radius: 18, y: 6)
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.2)) { vm.toggleDoubleClickZoom() }
                    }
            }
            .frame(minWidth: viewport.width, minHeight: viewport.height, alignment: .top)
            .padding(.vertical, 14)
            .background(FitWidthScrollNudger(command: vm.fitWidthScrollCommand))
        }
    }

    @ViewBuilder
    private func twoPageSpreadCanvas(
        first: ComicPage,
        firstImage: NSImage,
        second: ComicPage,
        secondImage: NSImage,
        viewport: CGSize
    ) -> some View {
        let isRTL = vm.detectionSettings.readingDirection == .rightToLeft
        let leftImg = isRTL ? secondImage : firstImage
        let rightImg = isRTL ? firstImage : secondImage

        let aspect1 = max(0.2, leftImg.size.width / max(1, leftImg.size.height))
        let aspect2 = max(0.2, rightImg.size.width / max(1, rightImg.size.height))
        let combinedAspect = aspect1 + aspect2
        let padW = max(160, viewport.width - 36)
        let padH = max(120, viewport.height - 28)
        let spreadHeight = min(padH, padW / combinedAspect)

        HStack(spacing: 2) {
            Image(nsImage: leftImg)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .frame(width: spreadHeight * aspect1, height: spreadHeight)

            Image(nsImage: rightImg)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .frame(width: spreadHeight * aspect2, height: spreadHeight)
        }
        .shadow(color: .black.opacity(0.6), radius: 22, y: 10)
        .scaleEffect(vm.zoomScale, anchor: .center)
        .offset(vm.panOffset)
        .onTapGesture(count: 2) {
            withAnimation(.easeOut(duration: 0.2)) { vm.toggleDoubleClickZoom() }
        }
    }

    private func isSingleSplashOrCover(page: ComicPage) -> Bool {
        if page.panels.count == 1, let only = page.panels.first, only.rect.area >= 0.70 {
            return true
        }
        // Keep full-bleed comic covers (Page 1) cleanly framed without slicing off the top logo/banner
        if page.index == 0, page.panels.contains(where: { $0.rect.area >= 0.62 }) {
            return true
        }
        return false
    }

    private func cameraTransform(
        page: ComicPage,
        baseSize: CGSize,
        viewport: CGSize,
        targetRect: NormalizedRect
    ) -> (scale: CGFloat, offset: CGSize) {
        let shouldShowFullPage = vm.isEditingPanels
            || vm.stageStyle == .normal
            || vm.cursor.isEstablishingShot
            || isSingleSplashOrCover(page: page)

        if shouldShowFullPage {
            return (1.0, .zero)
        }

        let panelW = max(12, baseSize.width * targetRect.width)
        let panelH = max(12, baseSize.height * targetRect.height)

        let availW = max(120, viewport.width * 0.88)
        let availH = max(120, viewport.height * 0.86)

        let rawScale = min(availW / panelW, availH / panelH)
        let scale = min(5.2, max(1.0, rawScale))

        let dx = (targetRect.midX - 0.5) * baseSize.width
        let dy = (targetRect.midY - 0.5) * baseSize.height

        return (scale, CGSize(width: -dx * scale, height: -dy * scale))
    }

    @ViewBuilder
    private func pageCanvas(page: ComicPage, nsImage: NSImage, viewport: CGSize) -> some View {
        let baseSize = fittedPageSize(for: nsImage.size, in: viewport)
        let targetRect = vm.currentPanel?.rect ?? .fullPage
        let splash = isSingleSplashOrCover(page: page)
        let transform = cameraTransform(page: page, baseSize: baseSize, viewport: viewport, targetRect: targetRect)
        let userZoom = vm.isNormalMode && !vm.isEditingPanels ? vm.zoomScale : 1.0
        let userPan = vm.isNormalMode && !vm.isEditingPanels ? vm.panOffset : .zero

        let activeZoom = transform.scale * (shouldAnimateKenBurns && !splash ? kenBurnsScale : 1.0) * userZoom
        let activeOffset = CGSize(
            width: transform.offset.width * (shouldAnimateKenBurns && !splash ? kenBurnsScale : 1.0) + userPan.width,
            height: transform.offset.height * (shouldAnimateKenBurns && !splash ? kenBurnsScale : 1.0) + userPan.height
        )

        let cameraAnimation: Animation? = {
            switch vm.transitionStyle {
            case .cinematicPan:
                return .interpolatingSpring(mass: 1.0, stiffness: 120, damping: 19)
            case .smoothFade:
                return .easeInOut(duration: 0.34)
            case .snappy:
                return .easeOut(duration: 0.10)
            }
        }()

        ZStack {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .antialiased(true)
                .frame(width: baseSize.width, height: baseSize.height)

            if !vm.isEditingPanels && !vm.cursor.isEstablishingShot && !vm.stageStyle.isNormalPageMode && !splash {
                SpotlightMaskOverlay(
                    panelRect: targetRect,
                    canvasSize: baseSize,
                    dimOpacity: spotlightOpacity,
                    showAccentBorder: vm.stageStyle == .spotlight
                )
                .frame(width: baseSize.width, height: baseSize.height)
                .allowsHitTesting(false)
            }

            if vm.isEditingPanels {
                panelEditorOverlay(page: page, canvasSize: baseSize)
                    .frame(width: baseSize.width, height: baseSize.height)
            }
        }
        .frame(width: baseSize.width, height: baseSize.height)
        .shadow(color: .black.opacity(0.55), radius: 20, y: 8)
        .scaleEffect(activeZoom, anchor: .center)
        .offset(activeOffset)
        .animation(cameraAnimation, value: vm.cursor)
        .animation(cameraAnimation, value: vm.stageStyle)
        .animation(cameraAnimation, value: vm.isEditingPanels)
        .onTapGesture(count: 2) {
            guard vm.isNormalMode, !vm.isEditingPanels else { return }
            withAnimation(.easeOut(duration: 0.2)) { vm.toggleDoubleClickZoom() }
        }
    }

    private var spotlightOpacity: Double {
        switch vm.stageStyle {
        case .spotlight: return 0.78
        case .cleanCrop: return 0.985
        case .normal: return 0.0
        }
    }

    private var shouldAnimateKenBurns: Bool {
        vm.kenBurnsEnabled && !vm.isEditingPanels && !vm.cursor.isEstablishingShot && !vm.stageStyle.isNormalPageMode
    }

    private func restartKenBurns() {
        kenBurnsScale = 1.0
        guard shouldAnimateKenBurns else { return }
        let dur = max(1.8, vm.currentDwellDuration)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.linear(duration: dur)) {
                kenBurnsScale = 1.036
            }
        }
    }

    // MARK: - Interactive Panel Editor Overlay

    @ViewBuilder
    private func panelEditorOverlay(page: ComicPage, canvasSize: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            let start = CGPoint(
                                x: min(1, max(0, value.startLocation.x / canvasSize.width)),
                                y: min(1, max(0, value.startLocation.y / canvasSize.height))
                            )
                            let curr = CGPoint(
                                x: min(1, max(0, value.location.x / canvasSize.width)),
                                y: min(1, max(0, value.location.y / canvasSize.height))
                            )
                            dragStartNorm = start
                            dragCurrentNorm = curr
                        }
                        .onEnded { _ in
                            if let s = dragStartNorm, let c = dragCurrentNorm {
                                let rect = NormalizedRect(
                                    x: min(s.x, c.x),
                                    y: min(s.y, c.y),
                                    width: abs(c.x - s.x),
                                    height: abs(c.y - s.y)
                                )
                                vm.addManualPanel(rect)
                            }
                            dragStartNorm = nil
                            dragCurrentNorm = nil
                        }
                )

            ForEach(Array(page.panels.enumerated()), id: \.element.id) { idx, panel in
                let isSelected = idx == vm.cursor.panelIndex
                let px = panel.rect.x * canvasSize.width
                let py = panel.rect.y * canvasSize.height
                let pw = panel.rect.width * canvasSize.width
                let ph = panel.rect.height * canvasSize.height

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(isSelected ? Color.orange.opacity(0.16) : Color.cyan.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(isSelected ? Color.orange : Color.cyan.opacity(0.85), lineWidth: isSelected ? 2.5 : 1.5)
                        )
                        .onTapGesture {
                            vm.cursor.panelIndex = idx
                        }

                    HStack(spacing: 4) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(isSelected ? Color.orange : Color.cyan.opacity(0.9), in: Capsule())

                        if page.panels.count > 1 {
                            Button {
                                vm.deletePanel(at: idx)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(4)
                                    .background(Color.red.opacity(0.85), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                }
                .frame(width: pw, height: ph)
                .offset(x: px, y: py)
            }

            if let s = dragStartNorm, let c = dragCurrentNorm {
                let x = min(s.x, c.x) * canvasSize.width
                let y = min(s.y, c.y) * canvasSize.height
                let w = abs(c.x - s.x) * canvasSize.width
                let h = abs(c.y - s.y) * canvasSize.height

                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.green.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                            .foregroundStyle(.green)
                    )
                    .frame(width: w, height: h)
                    .offset(x: x, y: y)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct SpotlightMaskOverlay: View {
    let panelRect: NormalizedRect
    let canvasSize: CGSize
    let dimOpacity: Double
    let showAccentBorder: Bool

    var body: some View {
        let hole = CGRect(
            x: panelRect.x * canvasSize.width,
            y: panelRect.y * canvasSize.height,
            width: panelRect.width * canvasSize.width,
            height: panelRect.height * canvasSize.height
        )

        ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: canvasSize))
                path.addRoundedRect(in: hole, cornerSize: CGSize(width: 4, height: 4))
            }
            .fill(Color(red: 0.04, green: 0.042, blue: 0.052).opacity(dimOpacity), style: FillStyle(eoFill: true))

            if showAccentBorder {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1.2)
                    .frame(width: hole.width, height: hole.height)
                    .offset(x: hole.minX, y: hole.minY)
            }
        }
    }
}

/// Captures native macOS trackpad two-finger scroll and mouse wheel events strictly over the comic stage
/// so zoomed-in pages scroll smoothly up/down (and left/right) without interfering with sidebars.
private struct ScrollWheelPanMonitor: NSViewRepresentable {
    let onScroll: (CGFloat, CGFloat, Bool) -> Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(view: view, onScroll: onScroll)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.view = nsView
        context.coordinator.onScroll = onScroll
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var view: NSView?
        var onScroll: ((CGFloat, CGFloat, Bool) -> Bool)?
        private var monitor: Any?

        func install(view: NSView, onScroll: @escaping (CGFloat, CGFloat, Bool) -> Bool) {
            self.view = view
            self.onScroll = onScroll
            guard monitor == nil else { return }

            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let view = self.view, let handler = self.onScroll else { return event }
                guard let window = view.window, event.window === window else { return event }

                let localPt = view.convert(event.locationInWindow, from: nil)
                guard view.bounds.contains(localPt) else { return event }

                let mult: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 14.0
                let dx = event.scrollingDeltaX * mult
                let dy = event.scrollingDeltaY * mult
                let isCmd = event.modifierFlags.contains(.command)

                let consumed = MainActor.assumeIsolated {
                    handler(dx, dy, isCmd)
                }
                return consumed ? nil : event
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}

/// Smoothly scrolls the enclosing NSScrollView in Fit-Width mode when the user presses Up/Down arrow keys.
private struct FitWidthScrollNudger: NSViewRepresentable {
    let command: (id: UUID, deltaY: CGFloat)?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let cmd = command, cmd.id != context.coordinator.lastID else { return }
        context.coordinator.lastID = cmd.id

        var parent: NSView? = nsView.superview
        while let current = parent {
            if let scrollView = current as? NSScrollView {
                let clip = scrollView.contentView
                let docHeight = scrollView.documentView?.bounds.height ?? 0
                let maxY = max(0, docHeight - clip.bounds.height)
                let curOrigin = clip.bounds.origin
                let isFlipped = scrollView.documentView?.isFlipped ?? true
                let nextY: CGFloat
                if isFlipped {
                    nextY = min(maxY, max(0, curOrigin.y + cmd.deltaY))
                } else {
                    nextY = min(maxY, max(0, curOrigin.y - cmd.deltaY))
                }
                NSAnimationContext.runAnimationGroup { anim in
                    anim.duration = 0.14
                    clip.animator().setBoundsOrigin(NSPoint(x: curOrigin.x, y: nextY))
                }
                scrollView.reflectScrolledClipView(clip)
                break
            }
            parent = current.superview
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var lastID: UUID? = nil }
}
