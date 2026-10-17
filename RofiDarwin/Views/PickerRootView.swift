import SwiftUI

public struct PickerRootView: View {
    @ObservedObject var viewModel: PickerViewModel
    @FocusState private var isFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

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

                if viewModel.isPassword {
                    SecureField("", text: $viewModel.searchText)
                        .font(.reformaGris(size: 15))
                        .textFieldStyle(.plain)
                        .foregroundColor(colorScheme == .dark ? .white : .black)
                        .focused($isFieldFocused)
                } else {
                    TextField("", text: $viewModel.searchText)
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

            Divider()
                .background(colorScheme == .dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08))

            // Items List
            if !viewModel.filteredItems.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(Array(viewModel.filteredItems.enumerated()), id: \.element.id) { index, item in
                                let isSelected = (index == viewModel.selectedIndex)
                                HStack(spacing: 12) {
                                    if let iconPath = item.iconPath, !iconPath.isEmpty {
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: 8))
                                            .foregroundColor(colorScheme == .dark ? .gray : Color(white: 0.5))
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
                                        : Color.clear
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                                .id(item.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .frame(maxHeight: 340)
                    .onChange(of: viewModel.selectedIndex) { newIndex in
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
        .frame(width: 640)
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
    }
}
