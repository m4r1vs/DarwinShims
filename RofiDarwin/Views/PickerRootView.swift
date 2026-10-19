import SwiftUI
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
                let isSelected = (index == viewModel.selectedIndex)
                let isMultiSelected = viewModel.multiSelectedIndices.contains(item.originalIndex)

                HStack(spacing: 12) {
                    // Multi-select ballot indicator
                    if viewModel.multiSelect {
                        let ballotStr = isMultiSelected
                            ? (viewModel.ballotSelected ?? " ")
                            : (viewModel.ballotUnselected ?? " ")
                        Text(ballotStr)
                            .font(.system(size: 14))
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                    }

                    // Icon if available
                    if viewModel.showIcons || item.iconPath != nil {
                        if let iconPath = item.iconPath, !iconPath.isEmpty {
                            if iconPath.hasPrefix("/") {
                                AsyncThumbnailView(path: iconPath, targetSize: 24)
                            } else {
                                Image(systemName: iconPath)
                                    .font(.system(size: 14))
                                    .foregroundColor(colorScheme == .dark ? .gray : Color(white: 0.5))
                                    .frame(width: 24, height: 24)
                            }
                        } else {
                            Image(systemName: "app.fill")
                                .font(.system(size: 14))
                                .foregroundColor(colorScheme == .dark ? .gray : Color(white: 0.5))
                                .frame(width: 24, height: 24)
                        }
                    }

                    Text(item.displayText)
                        .font(.reformaGris(size: 14))
                        .foregroundColor(
                            isSelected
                                ? (colorScheme == .dark ? .white : .black)
                                : (colorScheme == .dark ? Color(white: 0.88) : Color(white: 0.15))
                        )
                        .lineLimit(1)

                    Spacer()

                    if let info = item.info, !info.isEmpty {
                        Text(info)
                            .font(.reformaBlanca(size: 12))
                            .foregroundColor(colorScheme == .dark ? Color(white: 0.6) : Color(white: 0.45))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    isSelected
                        ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08))
                        : (hoveredIndex == index
                            ? (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.04))
                            : Color.clear)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                }
                .onTapGesture {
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

    // MARK: - Multi-Column Grid Layout (Wallpaper 3x4 or Emoji 12x8)
    @ViewBuilder
    private func renderGridView() -> some View {
        let cols = max(1, viewModel.columns)
        let gridItems = Array(repeating: GridItem(.flexible(), spacing: 12), count: cols)

        LazyVGrid(columns: gridItems, spacing: 12) {
            ForEach(Array(viewModel.filteredItems.enumerated()), id: \.element.id) { index, item in
                let isSelected = (index == viewModel.selectedIndex)
                let iconSize = CGFloat(viewModel.themeConfig.iconSize)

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
                    } else if !viewModel.themeConfig.elementTextEnabled {
                        // Emoji grid item: 50px icon with hidden text
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(isSelected ? Color.white.opacity(0.2) : Color.clear)
                            Text(item.displayText)
                                .font(.system(size: iconSize * 0.6))
                        }
                        .frame(width: iconSize, height: iconSize)
                    } else {
                        // Generic grid item
                        if let iconPath = item.iconPath, !iconPath.isEmpty {
                            AsyncThumbnailView(path: iconPath, targetSize: iconSize)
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
                    if inside { hoveredIndex = index } else if hoveredIndex == index { hoveredIndex = nil }
                }
                .onTapGesture {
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
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white.opacity(0.08))
                    Image(systemName: "photo")
                        .font(.system(size: targetSize * 0.3))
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
