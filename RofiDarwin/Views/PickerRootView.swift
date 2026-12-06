import SwiftUI
import AppKit
import ImageIO

public struct PickerRootView: View {
    @ObservedObject var viewModel: PickerViewModel
    @FocusState private var isFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredIndex: Int? = nil

    public init(viewModel: PickerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Search / Input Bar
            HStack(spacing: 12) {
                Text(viewModel.prompt)
                    .font(.reformaNegra(size: 14))
                    .foregroundColor(colorScheme == .dark ? Color(white: 0.95) : Color(white: 0.15))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                let placeholderText = viewModel.themeConfig.placeholder ?? ""

                if viewModel.isPassword {
                    SecureField(placeholderText, text: $viewModel.searchText)
                        .font(.reformaGris(size: 15))
                        .textFieldStyle(.plain)
                        .foregroundColor(colorScheme == .dark ? .white : .black)
                        .focused($isFieldFocused)
                } else {
                    TextField(placeholderText, text: $viewModel.searchText)
                        .font(.reformaGris(size: 15))
                        .textFieldStyle(.plain)
                        .foregroundColor(colorScheme == .dark ? .white : .black)
                        .focused($isFieldFocused)
                }

                if !viewModel.searchText.isEmpty {
                    Button(action: { viewModel.searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(colorScheme == .dark ? Color(white: 0.6) : Color(white: 0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))

            // Optional Message Banner (from -mesg or \0message\x1f)
            if let message = viewModel.message, !message.isEmpty {
                Divider()
                    .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))

                HStack(spacing: 8) {
                    Text(RofiItem.stripMarkupAndIsolates(message))
                        .font(.reformaBlanca(size: 12.5))
                        .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.75) : Color.black.opacity(0.65))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 7)
                .background(colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
            }

            // Only render listview if listview.enabled is true
            if viewModel.themeConfig.listviewEnabled {
                Divider()
                    .background(colorScheme == .dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08))

                ScrollViewReader { proxy in
                    ScrollView {
                        if viewModel.filteredItems.isEmpty {
                            VStack(spacing: 8) {
                                Spacer().frame(height: 50)
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 28))
                                    .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.3) : Color.black.opacity(0.3))
                                Text("No matching results")
                                    .font(.reformaBlanca(size: 13))
                                    .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.4) : Color.black.opacity(0.4))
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
                    .onChange(of: viewModel.selectedIndex) { _, newIndex in
                        if viewModel.filteredItems.indices.contains(newIndex) {
                            let targetId = viewModel.filteredItems[newIndex].id
                            withAnimation(.easeInOut(duration: 0.1)) {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }
                    }
                }

                // Compact footer bar for Emoji Grid showing currently selected emoji's description
                if viewModel.isEmojiGridMode, !viewModel.filteredItems.isEmpty {
                    Divider()
                        .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))

                    HStack(spacing: 8) {
                        if viewModel.filteredItems.indices.contains(viewModel.selectedIndex) {
                            let selected = viewModel.filteredItems[viewModel.selectedIndex]
                            Text(selected.displayText)
                                .font(.system(size: 16))
                            if let meta = selected.meta, !meta.isEmpty {
                                Text(meta)
                                    .font(.reformaBlanca(size: 12.5))
                                    .foregroundColor(colorScheme == .dark ? Color.white.opacity(0.72) : Color.black.opacity(0.62))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
                }
            }
        }
        .frame(width: viewModel.panelSize.width, height: viewModel.panelSize.height, alignment: .top)
        .glassEffect(
            .clear.tint(colorScheme == .dark ? Color(red: 21/255, green: 19/255, blue: 15/255).opacity(0.75) : Color.white.opacity(0.7)),
            in: .rect(cornerRadius: 28)
        )
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(
            RoundedRectangle(cornerRadius: 28)
                .stroke(
                    colorScheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.1),
                    lineWidth: 1
                )
        )
        .onAppear {
            isFieldFocused = true
        }
        .onChange(of: viewModel.filteredItems.count) { _, _ in
            hoveredIndex = nil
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
                        let ballotStr = isMultiSelected
                            ? (viewModel.ballotSelected ?? " ")
                            : (viewModel.ballotUnselected ?? " ")
                        Text(ballotStr)
                            .font(.system(size: 14))
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                    }

                    // Smart icon rendering (respects element-icon { enabled: false })
                    if viewModel.themeConfig.iconEnabled {
                        renderRowIcon(for: item)
                    }

                    Text(item.displayText)
                        .font(.reformaGris(size: 14))
                        .foregroundColor(
                            item.isNonSelectable
                                ? (colorScheme == .dark ? Color.white.opacity(0.45) : Color.black.opacity(0.42))
                                : (isSelected
                                    ? (colorScheme == .dark ? .white : .black)
                                    : (colorScheme == .dark ? Color(white: 0.88) : Color(white: 0.15)))
                        )
                        .lineLimit(1)

                    Spacer()

                    // Render subtitle (NEVER render opaque item.info)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.reformaBlanca(size: 12))
                            .foregroundColor(colorScheme == .dark ? Color(white: 0.58) : Color(white: 0.45))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    item.isNonSelectable
                        ? Color.clear
                        : (isSelected
                            ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08))
                            : (hoveredIndex == index
                                ? (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.04))
                                : Color.clear))
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func renderRowIcon(for item: RofiItem) -> some View {
        if item.isApplication, let bundlePath = item.appBundlePath {
            Image(nsImage: AppDiscovery.shared.icon(forBundlePath: bundlePath))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
        } else if let iconPath = item.iconPath, !iconPath.isEmpty {
            if iconPath.hasPrefix("/") {
                AsyncThumbnailView(path: iconPath, targetSize: 24)
            } else if NSImage(systemSymbolName: iconPath, accessibilityDescription: nil) != nil {
                Image(systemName: iconPath)
                    .font(.system(size: 14))
                    .foregroundColor(colorScheme == .dark ? Color(white: 0.72) : Color(white: 0.42))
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
                        RoundedRectangle(cornerRadius: 10)
                            .fill(
                                isSelected
                                    ? (colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.11))
                                    : (hoveredIndex == index
                                        ? (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05))
                                        : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(
                                        isSelected
                                            ? (colorScheme == .dark ? Color.white.opacity(0.32) : Color.black.opacity(0.20))
                                            : Color.clear,
                                        lineWidth: 1
                                    )
                            )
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
                                .font(.reformaGris(size: 13))
                                .foregroundColor(
                                    isSelected
                                        ? (colorScheme == .dark ? .white : .black)
                                        : (colorScheme == .dark ? Color(white: 0.85) : Color(white: 0.2))
                                )
                                .lineLimit(1)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(6)
                    .background(
                        isSelected && viewModel.themeConfig.iconSize < 100
                            ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08))
                            : (hoveredIndex == index && viewModel.themeConfig.iconSize < 100
                                ? (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.04))
                                : Color.clear)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10))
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

    @State private var thumbnail: NSImage?

    var body: some View {
        Group {
            if let img = thumbnail {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: targetSize, height: targetSize)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: targetSize >= 48 ? 12 : 6))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: targetSize >= 48 ? 12 : 6)
                        .fill(Color.white.opacity(0.08))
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
