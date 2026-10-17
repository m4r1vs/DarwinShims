import SwiftUI

public struct PickerRootView: View {
    @ObservedObject var viewModel: PickerViewModel
    @FocusState private var isFieldFocused: Bool

    public init(viewModel: PickerViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Search / Input Bar
            HStack(spacing: 12) {
                Text(viewModel.prompt)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(white: 0.95))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                if viewModel.isPassword {
                    SecureField("", text: $viewModel.searchText)
                        .font(.system(size: 15))
                        .textFieldStyle(.plain)
                        .foregroundColor(.white)
                        .focused($isFieldFocused)
                } else {
                    TextField("", text: $viewModel.searchText)
                        .font(.system(size: 15))
                        .textFieldStyle(.plain)
                        .foregroundColor(.white)
                        .focused($isFieldFocused)
                }

                if !viewModel.searchText.isEmpty {
                    Button(action: { viewModel.searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.gray)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Color(red: 21/255, green: 19/255, blue: 15/255).opacity(0.85))

            Divider()
                .background(Color.white.opacity(0.1))

            // Items List
            if !viewModel.filteredItems.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(viewModel.filteredItems.enumerated()), id: \.element.id) { index, item in
                                let isSelected = (index == viewModel.selectedIndex)
                                HStack(spacing: 12) {
                                    if let iconPath = item.iconPath, !iconPath.isEmpty {
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: 8))
                                            .foregroundColor(.gray)
                                    }

                                    Text(item.displayText)
                                        .font(.system(size: 14))
                                        .foregroundColor(isSelected ? .white : Color(white: 0.88))
                                        .lineLimit(1)

                                    Spacer()

                                    if let info = item.info, !info.isEmpty {
                                        Text(info)
                                            .font(.system(size: 12))
                                            .foregroundColor(.gray)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(
                                    isSelected
                                        ? Color.blue.opacity(0.4)
                                        : Color.clear
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 6))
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
        .background(
            Color(red: 21/255, green: 19/255, blue: 15/255).opacity(0.92)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(Color.white.opacity(0.15), lineWidth: 1)
        )
        .onAppear {
            isFieldFocused = true
        }
    }
}
