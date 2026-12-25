import SwiftUI
import AppModel
import Cleaning
import CleanerCore

/// Son temizlikler: ne zaman ne taşındı, geri koymak için tek düğme.
struct HistoryPage: View {
    @Environment(ScanViewModel.self) private var model
    @State private var problems: [UUID: String] = [:]
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Son temizlikler").font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Text("Çöp Kutusu'nu boşaltmadıysan öğeleri eski yerlerine koyabilirsin. Bu kayıt yalnızca Mac'inde durur.")
                    .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 24).padding(.top, 30)
            if model.history.isEmpty {
                EmptyState(symbol: "clock.arrow.circlepath", title: "Henüz temizlik yok",
                           message: "Çöp Kutusu'na taşıdıkların burada listelenir.") { EmptyView() }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.history) { section($0) }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func section(_ r: Receipt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(r.date.formatted(.dateTime.day().month(.wide).hour().minute().locale(Format.locale)))
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    Text("\(r.items.count) öğe • \(Format.bytes(r.bytes))").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("Hepsini geri al") { restore(r.items) }.buttonStyle(SoftButtonStyle()).disabled(working)
            }
            ForEach(r.items) { item in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text((item.original as NSString).abbreviatingWithTildeInPath).font(.system(size: 13))
                            .foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.middle)
                        if let p = problems[item.id] {
                            Text(p).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 12)
                    Text(Format.bytes(item.bytes)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.textSecondary)
                    Button("Geri al") { restore([item]) }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.blue).disabled(working)
                }
            }
        }
        .padding(14)
        .card()
    }

    private func restore(_ items: [Receipt.Item]) {
        working = true
        Task {
            var restored = false
            for item in items {
                problems[item.id] = await model.restore(item)
                if problems[item.id] == nil { restored = true }
            }
            working = false
            if restored { await model.rescanAfterRestore() }
        }
    }
}

struct FailureList: View {
    let failures: [CleanReport.Failure]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(failures) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text((f.finding.url.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(f.message).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .frame(width: 420).frame(maxHeight: 320)
    }
}
