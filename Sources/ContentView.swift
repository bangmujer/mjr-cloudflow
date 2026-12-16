import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var auth: DriveAuth
    @EnvironmentObject private var store: UploadStore
    @State private var showPicker = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    connectionCard
                    fileCard
                    segmentCard
                    progressCard
                    controls
                    if let file = store.completedFile {
                        completedCard(file)
                    }
                    logCard
                    footnote
                }
                .padding()
            }
            .navigationTitle("MJR CloudFlow")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Pengaturan") { showSettings = true }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(auth)
                    .environmentObject(store)
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { store.handlePicked(url: url) }
                case .failure(let error):
                    store.log("Picker gagal: \(error.localizedDescription)")
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            DriveLogoView(size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text("Upload ke Google Drive")
                    .font(.headline)
                Text("Resumable · segmen · foreground · Live Activity")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("v1.0.0")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Akun Google")
                .font(.subheadline.bold())
            if auth.isSignedIn {
                Text(auth.accountEmail ?? auth.accountName ?? "Terhubung")
                    .font(.callout)
                if auth.hasRefreshToken {
                    Text("Refresh token tersimpan — token diperbarui otomatis.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Tanpa refresh token — kalau token kedaluwarsa di tengah upload, login ulang / tempel token baru.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Belum login. Upload butuh akses ke Drive kamu — login di Pengaturan (OAuth) atau tempel access token.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Buka Pengaturan Google") { showSettings = true }
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("File")
                .font(.subheadline.bold())
            if let file = store.selected {
                Text(file.name)
                    .font(.callout)
                    .lineLimit(2)
                Text("\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) · \(file.mimeType)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Belum ada file. Pilih file besar dari Files — 6 GB didukung, dibaca per chunk tanpa dimuat ke memori.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button("Pilih File…") { showPicker = true }
                .buttonStyle(.bordered)
            TextField("Nama di Drive", text: $store.driveName)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .disableAutocorrection(true)
            TextField("ID Folder Drive (opsional)", text: $store.folderID)
                .textFieldStyle(.roundedBorder)
                .autocapitalization(.none)
                .disableAutocorrection(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var segmentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Segmen")
                    .font(.subheadline.bold())
                Spacer()
                Text("\(store.segmentCount) segmen")
                    .font(.callout)
                    .monospacedDigit()
            }
            Slider(value: Binding(
                get: { Double(store.segmentCount) },
                set: { store.segmentCount = max(1, min(60, Int($0.rounded()))) }
            ), in: 1...60, step: 1)
            .disabled(store.isUploading || store.hasCheckpoint)
            Text("Ukuran chunk ±\(ByteCountFormatter.string(fromByteCount: store.chunkSize, countStyle: .file)) · chunk perantara kelipatan 256 KB · dikirim berurutan, bisa dijeda per chunk.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if store.hasCheckpoint {
                Text("Segmen dikunci selama ada checkpoint — Batalkan dulu untuk mengubahnya.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            segmentGrid
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var segmentGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 10)
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(0..<store.segmentCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 3)
                    .fill(segmentColor(index))
                    .frame(height: 12)
            }
        }
    }

    private func segmentColor(_ index: Int) -> Color {
        if index < store.currentSegmentIndex { return .green }
        if index == store.currentSegmentIndex, store.totalBytes > 0, store.uploadedBytes > 0, store.uploadedBytes < store.totalBytes { return .blue }
        if case .done = store.state { return .green }
        return Color(.systemGray4)
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(statusText)
                    .font(.subheadline.bold())
                Spacer()
                Text("\(Int(store.progress * 100))%")
                    .font(.title3.bold())
                    .monospacedDigit()
            }
            ProgressView(value: store.progress)
            HStack {
                Text("\(ByteCountFormatter.string(fromByteCount: store.uploadedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file))")
                Spacer()
                if store.speedBytesPerSec > 0 {
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(store.speedBytesPerSec), countStyle: .file))/dtk")
                }
                if let eta = store.etaSeconds {
                    Text("sisa ±\(eta / 60) m \(eta % 60) dtk")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            if store.state == .uploading {
                Text("Segmen \(store.currentSegmentIndex + 1)/\(store.segmentCount) · berjalan \(store.elapsedSeconds) dtk · layar dijaga menyala.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var statusText: String {
        switch store.state {
        case .idle: return store.selected == nil ? "Siap" : "Siap di-upload"
        case .uploading: return "Mengunggah…"
        case .paused: return "Jeda"
        case .done: return "Selesai"
        case .failed(let message): return "Gagal: \(message)"
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button(store.state == .paused ? "Lanjutkan" : "Upload") {
                store.startUpload()
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.selected == nil || store.isUploading || !auth.isSignedIn)
            if store.isUploading {
                Button("Jeda") { store.pauseUpload() }
                    .buttonStyle(.bordered)
            }
            if store.isUploading || store.state == .paused || store.hasCheckpoint {
                Button("Batal") { store.cancelUpload() }
                    .buttonStyle(.bordered)
                    .tint(.red)
            }
            Spacer()
        }
    }

    private func completedCard(_ file: DriveFileInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Selesai di Drive")
                .font(.subheadline.bold())
            Text("File ID: \(file.id)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Link("Buka di Google Drive", destination: URL(string: "https://drive.google.com/file/d/\(file.id)/view")!)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Log")
                .font(.subheadline.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(store.logLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 180)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var footnote: some View {
        Text("Foreground: biarkan app terbuka di depan selama upload. Kalau app ditutup atau HP terkunci lama, iOS menghentikan upload — tekan Lanjutkan untuk resume dari byte terakhir yang dikonfirmasi server (sesi berlaku 1 minggu). Jujur soal kecepatan: Drive menerima chunk berurutan, jadi 60 segmen bukan 60 koneksi paralel — yang mempercepat adalah chunk besar + tidak mengulang dari nol. Batas Drive: 1 file sampai 5 TB, upload harian 750 GB per akun.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
