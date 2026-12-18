import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            Sidebar(selection: $model.section)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
        } detail: {
            Group {
                switch model.section {
                case .notices: GeneratorView()
                case .scans: ScansView()
                }
            }
            .navigationTitle(model.section.title)
            .navigationSubtitle(model.section.subtitle)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.showsRules = true
                    } label: {
                        Label("Регламент и правила", systemImage: "questionmark.circle")
                    }
                    .help("Как программа обрабатывает реестр и сканы")
                }
            }
        }
        .sheet(isPresented: $model.showsRules) {
            RulesView()
        }
    }
}

private struct Sidebar: View {
    @Binding var selection: AppSection

    var body: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { selection }, set: { if let value = $0 { selection = value } })) {
                Section("Инструменты") {
                    ForEach(AppSection.allCases) { section in
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(section.title)
                                Text(section.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: section.symbol)
                        }
                        .padding(.vertical, 3)
                        .tag(section)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            BrandFooter()
                .padding(12)
        }
    }
}

private struct BrandFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let updates = model.updates
        HStack(spacing: 10) {
            if let logo = AppResources.logo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text("Штрафинатор")
                    Text("2000").foregroundStyle(Color.brand)
                }
                .font(.callout.weight(.bold))
                if let version = updates.version {
                    Button {
                        updates.checkNow()
                    } label: {
                        Label(updates.available.map { "Обновить до \($0)" } ?? "Версия \(version)",
                              systemImage: updates.available == nil ? "arrow.clockwise" : "arrow.down.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(updates.available == nil ? Color.secondary : Color.accentColor)
                    .disabled(model.processingFiles || !updates.isReady)
                    .help(model.processingFiles ? "Дождись завершения обработки файлов" : "Проверить обновления")
                }
            }
            Spacer(minLength: 0)
        }
    }
}
