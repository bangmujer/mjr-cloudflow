import SwiftUI
import UniformTypeIdentifiers

// MJR CloudFlow v1.1.0 — 5-tab shell (Ringkasan, Transfer, Drive, File,
// Pengaturan) following the ChatGPT design review of 2026-12-28:
// glass only on navigation chrome, flat grouped content, one blue
// accent, status always icon + text, filenames middle-truncated,
// emails masked on the dashboard. The Google Drive upload flow itself
// is unchanged from v1.0.0 and lives in the Transfer tab. MEGA and
// OneDrive are listed honestly as not yet connected — no fake data.

struct ContentView: View {
    @EnvironmentObject private var auth: DriveAuth
    @EnvironmentObject private var store: UploadStore
    @State private var selectedTab = 0
    @State private var showPicker = false

    var body: some View {
        TabView(selection: $selectedTab) {
            overviewTab
                .tabItem { Label("Ringkasan", systemImage: "square.grid.2x2") }
                .tag(0)
            transferTab
                .tabItem { Label("Transfer", systemImage: "arrow.up.arrow.down") }
                .badge(store.isUploading ? 1 : 0)
                .tag(1)
            driveTab
                .tabItem { Label("Drive", systemImage: "cloud") }
                .tag(2)
            fileTab
                .tabItem { Label("File", systemImage: "folder") }
                .tag(3)
            SettingsView(embedded: true)
                .tabItem { Label("Pengaturan", systemImage: "gearshape") }
                .tag(4)
        }
        // .data = semua file (zip, ipa, mkv, ekstensi tak dikenal).
        // .item membuat file abu-abu/tidak bisa dipilih di picker.
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { store.handlePicked(url: url) }
            case .failure(let error):
                store.log("Picker gagal: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Ringkasan

    private var overviewTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    accountSummaryCard
                    activeTransferCard
                    quickActions
                    footnote
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Ringkasan")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            DriveLogoView(size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("MJR CloudFlow")
                    .font(.headline)
                Text("One App. Every Cloud. Maximum Speed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("v1.1.5")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var accountSummaryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("AKUN CLOUD")
            providerRow(
                icon: "triangle.fill", iconColor: .green,
                name: "Google Drive",
                detail: auth.isSignedIn ? maskedEmail(auth.accountEmail ?? auth.accountName) : "Belum terhubung",
                status: auth.isSignedIn ? ("checkmark.circle.fill", "Terhubung", Color.green) : ("exclamationmark.circle.fill", "Perlu masuk", Color.orange)
            )
            Divider().padding(.leading, 44)
            providerRow(
                icon: "lock.fill", iconColor: Color(red: 0.85, green: 0.15, blue: 0.18),
                name: "MEGA",
                detail: "Terenkripsi ujung-ke-ujung",
                status: ("clock.fill", "Prototipe SDK", Color.secondary)
            )
            Divider().padding(.leading, 44)
            providerRow(
                icon: "cloud.fill", iconColor: Color(red: 0.16, green: 0.66, blue: 0.92),
                name: "OneDrive",
                detail: "Microsoft Graph",
                status: ("clock.fill", "Segera", Color.secondary)
            )
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var activeTransferCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("TRANSFER")
            if store.isUploading || store.state == .paused {
                HStack(spacing: 8) {
                    Image(systemName: store.isUploading ? "arrow.up.circle.fill" : "pause.circle.fill")
                        .foregroundStyle(store.isUploading ? Color.blue : Color.orange)
                    Text(store.selected?.name ?? "File")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(Int(store.progress * 100))%")
                        .font(.callout.bold())
                        .monospacedDigit()
                }
                ProgressView(value: store.progress)
                Text(store.isUploading ? "Mengunggah ke Google Drive" : "Dijeda — lanjutkan dari tab Transfer")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if case .done = store.state, let file = store.completedFile {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Selesai diunggah ke Google Drive")
                        .font(.callout.weight(.medium))
                    Spacer()
                }
                Text("File ID: \(file.id)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Tidak ada transfer aktif.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("File yang kamu unggah akan muncul di sini.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button("Buka Transfer") { selectedTab = 1 }
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("TINDAKAN CEPAT")
            Button {
                selectedTab = 1
                showPicker = true
            } label: {
                Label("Upload file ke Google Drive", systemImage: "arrow.up.doc")
            }
            .font(.callout)
            Button {
                selectedTab = 4
            } label: {
                Label(auth.isSignedIn ? "Kelola akun Google" : "Hubungkan Google Drive", systemImage: "person.crop.circle")
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Transfer (upload flow, unchanged from v1.0.0)

    private var transferTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Transfer")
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
            Button("Buka Pengaturan Google") { selectedTab = 4 }
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("File")
                .font(.subheadline.bold())
            if let file = store.selected {
                Text(file.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)) · \(file.mimeType)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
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
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    .lineLimit(2)
                Spacer()
                Text("\(Int(store.progress * 100))%")
                    .font(.title3.bold())
                    .monospacedDigit()
            }
            ProgressView(value: store.progress)
                .accessibilityValue("\(Int(store.progress * 100)) persen")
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
                Text("Segmen \(store.currentSegmentIndex + 1)/\(store.segmentCount) · berjalan \(store.elapsedSeconds) dtk · layar dijaga menyala. Google Drive mengunggah segmen secara berurutan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                .lineLimit(1)
                .truncationMode(.middle)
            Link("Buka di Google Drive", destination: URL(string: "https://drive.google.com/file/d/\(file.id)/view")!)
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Drive (accounts)

    private var driveTab: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 0) {
                        sectionLabel("AKUN CLOUD")
                        providerRow(
                            icon: "triangle.fill", iconColor: .green,
                            name: "Google Drive",
                            detail: auth.isSignedIn ? maskedEmail(auth.accountEmail ?? auth.accountName) : "Belum terhubung",
                            status: auth.isSignedIn ? ("checkmark.circle.fill", "Terhubung", Color.green) : ("exclamationmark.circle.fill", "Perlu masuk", Color.orange)
                        )
                        Divider().padding(.leading, 44)
                        providerRow(
                            icon: "lock.fill", iconColor: Color(red: 0.85, green: 0.15, blue: 0.18),
                            name: "MEGA",
                            detail: "Terenkripsi ujung-ke-ujung",
                            status: ("clock.fill", "Prototipe SDK", Color.secondary)
                        )
                        Divider().padding(.leading, 44)
                        providerRow(
                            icon: "cloud.fill", iconColor: Color(red: 0.16, green: 0.66, blue: 0.92),
                            name: "OneDrive",
                            detail: "Microsoft Graph",
                            status: ("clock.fill", "Segera", Color.secondary)
                        )
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 0) {
                        sectionLabel("SERVER & PROTOKOL")
                        providerRow(
                            icon: "server.rack", iconColor: .secondary,
                            name: "FTP & SFTP",
                            detail: "Kelola koneksi server",
                            status: ("clock.fill", "Segera", Color.secondary)
                        )
                        Divider().padding(.leading, 44)
                        providerRow(
                            icon: "globe", iconColor: .secondary,
                            name: "WebDAV",
                            detail: "Server WebDAV",
                            status: ("clock.fill", "Segera", Color.secondary)
                        )
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Text("MEGA sedang disiapkan lewat SDK resmi MEGA dan wajib lolos bukti round-trip dengan klien resmi sebelum bisa dipakai. OneDrive menyusul lewat Microsoft Graph. Yang belum terhubung tidak ditampilkan seolah berfungsi.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Drive")
        }
    }

    // MARK: - File

    private var fileTab: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "folder")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("Penjelajah file belum tersedia")
                    .font(.headline)
                Text("Versi ini fokus upload ke Google Drive dari tab Transfer. Daftar file Drive, MEGA, dan OneDrive menyusul setelah provider-nya terhubung.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Upload file") {
                    selectedTab = 1
                    showPicker = true
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("File")
        }
    }

    // MARK: - Shared pieces

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 8)
    }

    private func providerRow(icon: String, iconColor: Color, name: String, detail: String, status: (String, String, Color)) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(iconColor)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body.weight(.medium))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: status.0)
                Text(status.1)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(status.2)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(detail), \(status.1)")
    }

    private func maskedEmail(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "Terhubung" }
        let parts = value.split(separator: "@", maxSplits: 1)
        guard parts.count == 2, let first = parts[0].first else { return value }
        return "\(first)•••@\(parts[1])"
    }

    private var footnote: some View {
        Text("Foreground: biarkan app terbuka di depan selama upload. Kalau app ditutup atau HP terkunci lama, iOS menghentikan upload — tekan Lanjutkan untuk resume dari byte terakhir yang dikonfirmasi server (sesi berlaku 1 minggu). Jujur soal kecepatan: Drive menerima chunk berurutan, jadi 60 segmen bukan 60 koneksi paralel — yang mempercepat adalah chunk besar + tidak mengulang dari nol. Batas Drive: 1 file sampai 5 TB, upload harian 750 GB per akun.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
