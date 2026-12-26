import SwiftUI
import AppKit
import ImageIO

public struct PickerRootView: View {
    @ObservedObject var viewModel: PickerViewModel
    @FocusState private var isFieldFocused: Bool
    @State private var hoveredIndex: Int? = nil
    @State private var scroll = ListScroll()
    @Environment(\.colorScheme) private var colorScheme

    public init(viewModel: PickerViewModel) {
        self.viewModel = viewModel
    }

    /// Room in the window for the shadow
    static let margin: CGFloat = 40
    /// Shape and colors are those of Hey Computer's floating prompt, which opens in the same place
    static let panelRadius: CGFloat = 24
    static let panelShape = RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
    /// Rows keep this distance to the panel's edge, and their corners follow its corners
    private static let rowInset: CGFloat = 10
    private static let rowShape = RoundedRectangle(cornerRadius: panelRadius - rowInset, style: .continuous)

    private func highlight(isSelected: Bool, isHovered: Bool) -> Color {
        isSelected ? .primary.opacity(0.12) : (isHovered ? .primary.opacity(0.05) : .clear)
    }

    private var isDark: Bool { colorScheme == .dark }

    /// Keeps text readable over an app of the other appearance, and lets its colors through
    private var paper: Color {
        (isDark
            ? Color(.displayP3, red: 15 / 255, green: 10 / 255, blue: 9 / 255)
            : Color(.displayP3, red: 255 / 255, green: 252 / 255, blue: 240 / 255)
        ).opacity(0.35)
    }

    private var isCollapsedPill: Bool {
        viewModel.hidesResultsWhenEmpty && viewModel.searchText.isEmpty
    }

    private var currentPanelHeight: CGFloat {
        if !viewModel.themeConfig.listviewEnabled || isCollapsedPill {
            return 56
        }
        return viewModel.panelSize.height
    }

    private var animatedCardSize: CGSize {
        CGSize(width: viewModel.panelSize.width, height: currentPanelHeight)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Search / Input Bar
            HStack(spacing: 12) {
                if !viewModel.prompt.isEmpty {
                    Text(viewModel.prompt)
                        .font(.picker(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.09), in: .capsule)
                }

                let placeholderText = viewModel.themeConfig.placeholder ?? ""

                ZStack(alignment: .leading) {
                    // A field's own placeholder comes in a color of its own
                    if viewModel.searchText.isEmpty {
                        Text(placeholderText)
                            .foregroundStyle(.secondary.opacity(0.75))
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    Group {
                        if viewModel.isPassword {
                            SecureField("", text: $viewModel.searchText)
                        } else {
                            TextField("", text: $viewModel.searchText)
                        }
                    }
                    .textFieldStyle(.plain)
                    .foregroundStyle(.primary)
                    // The insertion point
                    .tint(.primary)
                    .focused($isFieldFocused)
                    .accessibilityLabel(placeholderText)
                }
                .font(.picker(size: 17))

                if !viewModel.searchText.isEmpty {
                    Button(action: { viewModel.searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 56)

            // Optional Message Banner (from -mesg or \0message\x1f)
            if let message = viewModel.message, !message.isEmpty, !isCollapsedPill {
                HStack(spacing: 8) {
                    Text(RofiItem.stripMarkupAndIsolates(message))
                        .font(.picker(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

            // Results listview (hidden while collapsed into search pill in combi mode)
            if viewModel.themeConfig.listviewEnabled && !isCollapsedPill {
                Divider()

                ScrollViewReader { proxy in
                    ScrollView {
                        if viewModel.filteredItems.isEmpty {
                            VStack(spacing: 8) {
                                Spacer().frame(height: 50)
                                Image(systemName: viewModel.combiSearchScript != nil ? "globe" : "magnifyingglass")
                                    .font(.system(size: 28))
                                    .foregroundStyle(.tertiary)
                                Text(
                                    viewModel.combiSearchScript != nil
                                        ? "Press Return to search web for \"\(viewModel.searchText)\""
                                        : "No matching results"
                                )
                                .font(.picker(size: 13))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if viewModel.columns > 1 {
                            renderGridView()
                        } else {
                            renderListView()
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .modifier(ReportsScroll(scroll: scroll))
                    .onChange(of: viewModel.selectedIndex) { _, newIndex in
                        if viewModel.filteredItems.indices.contains(newIndex) {
                            let targetId = viewModel.filteredItems[newIndex].id
                            withAnimation(.easeInOut(duration: 0.1)) {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }
                    }
                }
                .transition(.opacity)

                // Compact footer bar for Emoji Grid showing currently selected emoji's description
                if viewModel.isEmojiGridMode, !viewModel.filteredItems.isEmpty {
                    HStack(spacing: 8) {
                        if viewModel.filteredItems.indices.contains(viewModel.selectedIndex) {
                            let selected = viewModel.filteredItems[viewModel.selectedIndex]
                            Text(selected.displayText)
                                .font(.system(size: 16))
                            if let meta = selected.meta, !meta.isEmpty {
                                Text(meta)
                                    .font(.picker(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: currentPanelHeight, alignment: .top)
        .overlayPreferenceValue(ListBoundsKey.self) { list in
            GeometryReader { panel in
                if let list {
                    EdgeScrollBar(scroll: scroll, panel: panel.size, radius: Self.panelRadius, top: panel[list].minY)
                }
            }
        }
        .clipShape(Self.panelShape)
        // The system's glass is a light gray on a dark page, and a dark tint only makes it grayer
        .background(.black.opacity(isDark ? 0.3 : 0), in: Self.panelShape)
        .glassEffect(.regular, in: Self.panelShape)
        .background(paper, in: Self.panelShape)
        .overlay(Self.panelShape.strokeBorder(isDark ? .white.opacity(0.14) : .black.opacity(0.10)))
        .shadow(color: .black.opacity(isDark ? 0.34 : 0.10), radius: 20, y: 8)
        .animation(
            viewModel.animationsEnabled
                ? .spring(response: 0.30, dampingFraction: 0.86, blendDuration: 0.08)
                : nil,
            value: animatedCardSize
        )
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            focusInputField()
        }
        .onChange(of: viewModel.focusTrigger) { _, _ in
            focusInputField()
        }
        .onChange(of: viewModel.filteredItems.count) { _, _ in
            hoveredIndex = nil
        }
    }

    private func focusInputField() {
        isFieldFocused = false
        DispatchQueue.main.async {
            isFieldFocused = true
        }
    }

    // MARK: - 1-Column List Layout
    @ViewBuilder
    private func renderListView() -> some View {
        LazyVStack(spacing: 3) {
            ForEach(Array(viewModel.filteredItems.enumerated()), id: \.element.id) { index, item in
                let isSelected = (!item.isNonSelectable && index == viewModel.selectedIndex)
                let isMultiSelected = viewModel.multiSelectedIndices.contains(item.originalIndex)

                HStack(spacing: 12) {
                    // Multi-select ballot indicator
                    if viewModel.multiSelect && !item.isNonSelectable {
                        renderBallotIndicator(isMultiSelected: isMultiSelected, isSelected: isSelected)
                    }

                    // Smart icon rendering (respects element-icon { enabled: false })
                    if viewModel.themeConfig.iconEnabled {
                        renderRowIcon(for: item)
                    }

                    Text(item.displayText)
                        .font(.picker(size: 14))
                        .foregroundStyle(item.isNonSelectable ? .secondary : .primary)
                        .lineLimit(1)

                    Spacer()

                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.accentColor.opacity(0.85))
                    }

                    // Render subtitle (NEVER render opaque item.info)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.picker(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    highlight(isSelected: isSelected, isHovered: hoveredIndex == index),
                    in: Self.rowShape
                )
                .contentShape(Rectangle())
                .onHover { inside in
                    guard !item.isNonSelectable else { return }
                    if inside { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                }
                .onTapGesture {
                    guard !item.isNonSelectable else { return }
                    viewModel.selectedIndex = index
                    if viewModel.multiSelect {
                        viewModel.toggleMultiSelect(index: item.originalIndex)
                    } else {
                        SessionManager.shared.acceptCurrentSession()
                    }
                }
                .id(item.id)
            }
        }
        .padding(Self.rowInset)
    }

    private func containsPrivateUseGlyph(_ text: String) -> Bool {
        text.unicodeScalars.contains { s in
            (0xE000...0xF8FF).contains(s.value) || (0xF0000...0xFFFFD).contains(s.value)
        }
    }

    @ViewBuilder
    private func renderBallotIndicator(isMultiSelected: Bool, isSelected: Bool) -> some View {
        let custom = isMultiSelected ? viewModel.ballotSelected : viewModel.ballotUnselected
        if let customStr = custom, customStr.isEmpty {
            EmptyView()
        } else if let customStr = custom, !containsPrivateUseGlyph(customStr) {
            Text(customStr)
                .font(.system(size: 13))
                .foregroundColor(isMultiSelected || isSelected ? .accentColor : .secondary)
        } else {
            Image(systemName: isMultiSelected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(
                    isMultiSelected
                        ? .accentColor
                        : .secondary
                )
        }
    }

    @ViewBuilder
    private func renderRowIcon(for item: RofiItem) -> some View {
        if item.isApplication, let bundlePath = item.appBundlePath {
            Image(nsImage: AppDiscovery.shared.icon(forBundlePath: bundlePath))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
        } else if item.isScriptEntry {
            IconTile(icon: item.iconPath ?? "", color: item.iconColor, size: 24)
        } else if let iconPath = item.iconPath, !iconPath.isEmpty {
            if iconPath.hasPrefix("/") {
                AsyncThumbnailView(path: iconPath, targetSize: 24)
            } else if NSImage(systemSymbolName: iconPath, accessibilityDescription: nil) != nil {
                Image(systemName: iconPath)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            // Omit icon slot for Nerd Font glyphs or unrecognized icon names
        }
    }

    // MARK: - Multi-Column Grid Layout (Wallpaper 3x4 or Emoji Grid)
    @ViewBuilder
    private func renderGridView() -> some View {
        let cols = max(1, viewModel.columns)
        let spacing: CGFloat = viewModel.isEmojiGridMode ? 6 : 12
        let gridItems = Array(repeating: GridItem(.flexible(), spacing: spacing), count: cols)

        LazyVGrid(columns: gridItems, spacing: spacing) {
            ForEach(Array(viewModel.filteredItems.enumerated()), id: \.element.id) { index, item in
                let isSelected = (!item.isNonSelectable && index == viewModel.selectedIndex)
                let iconSize = CGFloat(viewModel.themeConfig.iconSize)

                if viewModel.isEmojiGridMode {
                    let emojiFontSize = CGFloat(viewModel.themeConfig.elementTextFontSize ?? 28)
                    let tileSize = max(44, emojiFontSize + 18)
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(highlight(isSelected: isSelected, isHovered: hoveredIndex == index))
                        Text(item.displayText)
                            .font(.system(size: emojiFontSize))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: tileSize)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        guard !item.isNonSelectable else { return }
                        if inside { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                    }
                    .onTapGesture {
                        guard !item.isNonSelectable else { return }
                        viewModel.selectedIndex = index
                        if viewModel.multiSelect {
                            viewModel.toggleMultiSelect(index: item.originalIndex)
                        } else {
                            SessionManager.shared.acceptCurrentSession()
                        }
                    }
                    .id(item.id)
                } else {
                    VStack(spacing: 6) {
                        if iconSize >= 100 {
                            // Wallpaper grid item: 200px thumbnail
                            AsyncThumbnailView(path: item.iconPath, targetSize: iconSize)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(
                                            isSelected
                                                ? Color.accentColor
                                                : (hoveredIndex == index ? Color.white.opacity(0.35) : Color.clear),
                                            lineWidth: isSelected ? 3 : 1.5
                                        )
                                )
                        } else if viewModel.themeConfig.iconEnabled, let iconPath = item.iconPath, !iconPath.isEmpty {
                            if iconPath.hasPrefix("/") {
                                AsyncThumbnailView(path: iconPath, targetSize: iconSize)
                            } else if NSImage(systemSymbolName: iconPath, accessibilityDescription: nil) != nil {
                                Image(systemName: iconPath)
                                    .font(.system(size: iconSize * 0.6))
                                    .frame(width: iconSize, height: iconSize)
                            }
                        }

                        if viewModel.themeConfig.elementTextEnabled {
                            Text(item.displayText)
                                .font(.picker(size: 13))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(6)
                    .background(
                        // Big thumbnails get an outline instead
                        iconSize < 100
                            ? highlight(isSelected: isSelected, isHovered: hoveredIndex == index)
                            : .clear,
                        in: .rect(cornerRadius: 12, style: .continuous)
                    )
                    .contentShape(Rectangle())
                    .onHover { inside in
                        guard !item.isNonSelectable else { return }
                        if inside { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                    }
                    .onTapGesture {
                        guard !item.isNonSelectable else { return }
                        viewModel.selectedIndex = index
                        if viewModel.multiSelect {
                            viewModel.toggleMultiSelect(index: item.originalIndex)
                        } else {
                            SessionManager.shared.acceptCurrentSession()
                        }
                    }
                    .id(item.id)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

// MARK: - Async Downsampled Thumbnail Loader
struct AsyncThumbnailView: View {
    let path: String?
    let targetSize: CGFloat
    var cornerRadius: CGFloat?

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius ?? (targetSize >= 48 ? 12 : 6))
    }

    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let img = thumbnail {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: targetSize, height: targetSize)
                    .clipped()
                    .clipShape(shape)
            } else {
                ZStack {
                    shape
                        .fill(Color.primary.opacity(0.08))
                    Image(systemName: "photo")
                        .font(.system(size: targetSize * 0.35))
                        .foregroundColor(Color.gray.opacity(0.6))
                }
                .frame(width: targetSize, height: targetSize)
            }
        }
        .task(id: path) {
            loadThumbnail()
        }
    }

    private func loadThumbnail() {
        guard let p = path, !p.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let fileUrl = URL(fileURLWithPath: p)
            guard let source = CGImageSourceCreateWithURL(fileUrl as CFURL, nil) else { return }
            let maxPixel = Int(targetSize * 2) // 2x for retina resolution
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                let img = NSImage(cgImage: cgImage, size: NSSize(width: targetSize, height: targetSize))
                DispatchQueue.main.async {
                    self.thumbnail = img
                }
            }
        }
    }
}
