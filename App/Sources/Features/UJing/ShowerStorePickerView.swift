import SwiftUI

/// 选澡堂：按区片（东/西/南/北/中）分组，组内按楼栋号数字排序。
///
/// 45 个澡堂平铺没法选，所以单独一页：分组 + 数字排序 + 搜索。
struct ShowerStorePickerView: View {
    let stores: [UJingModels.ShowerStore]
    let selectedID: String?
    let onSelect: (UJingModels.ShowerStore) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""

    private var filtered: [UJingModels.ShowerStore] {
        let text = keyword.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return stores }
        return stores.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    private var sections: [ShowerStoreGrouping.Section] {
        ShowerStoreGrouping.sections(filtered)
    }

    var body: some View {
        List {
            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.stores) { store in
                        Button {
                            onSelect(store)
                            dismiss()
                        } label: {
                            HStack {
                                Text(store.name).font(.subheadline)
                                Spacer()
                                if store.free > 0 {
                                    Text(ShowerStoreGrouping.freeText(store))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.green)
                                } else {
                                    Text(ShowerStoreGrouping.freeText(store))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if store.id == selectedID {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("选择澡堂")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $keyword, prompt: "搜索澡堂名")
    }
}
