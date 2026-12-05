import SwiftUI

struct ModelPickerSheet: View {
    let profiles: [APIProfile]
    @Binding var selectedProfileId: String?
    @Binding var selectedModel: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(profiles) { profile in
                    Section(profile.name) {
                        ForEach(profile.models, id: \.self) { model in
                            Button {
                                selectedProfileId = profile.id
                                selectedModel = model
                                Haptics.tap()
                                dismiss()
                            } label: {
                                HStack {
                                    Text(model)
                                    Spacer()
                                    if selectedProfileId == profile.id && selectedModel == model {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.cyan)
                                    }
                                }
                            }
                        }
                        if profile.models.isEmpty {
                            Text("Нет моделей — обновите список в настройках")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Модель / провайдер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}
