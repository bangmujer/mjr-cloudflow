import SwiftUI

struct SettingsView: View {
    var embedded: Bool = false

    @EnvironmentObject private var auth: DriveAuth
    @EnvironmentObject private var store: UploadStore
    @Environment(\.dismiss) private var dismiss

    @State private var pastedToken = ""
    @State private var pastedRefresh = ""
    @State private var testing = false
    @State private var testResult = ""
    @State private var signingIn = false
    @State private var authError = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Login Google (OAuth, disarankan)") {
                    Text("Client ID bawaan sudah terisi (project Google Cloud \"MJR CloudFlow\") — tinggal tap Login dengan Google, masuk lewat web, selesai. Scope: drive.file — hanya file yang dibuat app ini yang bisa diakses, sesuai izin Drive. Kolom di bawah hanya perlu diganti kalau kamu pakai project Google Cloud sendiri.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("OAuth Client ID", text: $auth.clientID)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Button(signingIn ? "Membuka Google…" : "Login dengan Google") {
                        Task {
                            signingIn = true
                            authError = ""
                            do {
                                try await auth.signInWithGoogle()
                                testResult = "Login berhasil."
                            } catch {
                                authError = error.localizedDescription
                            }
                            signingIn = false
                        }
                    }
                    .disabled(signingIn || auth.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !authError.isEmpty {
                        Text(authError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    if auth.isSignedIn {
                        Button("Uji koneksi Drive") {
                            Task {
                                testing = true
                                testResult = ""
                                do {
                                    let about = try await auth.fetchAbout()
                                    var parts: [String] = []
                                    if let email = about.user?.emailAddress { parts.append(email) }
                                    if let usage = about.storageQuota?.usage, let limit = about.storageQuota?.limit,
                                       let u = Int64(usage), let l = Int64(limit) {
                                        parts.append("\(ByteCountFormatter.string(fromByteCount: u, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: l, countStyle: .file)) terpakai")
                                    }
                                    testResult = parts.joined(separator: " · ")
                                } catch {
                                    testResult = "Gagal: \(error.localizedDescription)"
                                }
                                testing = false
                            }
                        }
                        .disabled(testing)
                        Button("Keluar (hapus token)", role: .destructive) {
                            auth.signOut()
                            testResult = "Token dihapus dari Keychain."
                        }
                    }
                    if !testResult.isEmpty {
                        Text(testResult)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Tempel token (alternatif cepat)") {
                    Text("Access token bisa diambil dari Google OAuth Playground (scope drive.file). Token ditempel disimpan di Keychain, tidak pernah dikirim ke mana pun selain googleapis.com. Jangan kirim token lewat chat.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    SecureField("Access token", text: $pastedToken)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    SecureField("Refresh token (opsional)", text: $pastedRefresh)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                    Button("Simpan token") {
                        auth.savePastedAccessToken(pastedToken, refreshToken: pastedRefresh.isEmpty ? nil : pastedRefresh)
                        pastedToken = ""
                        pastedRefresh = ""
                        testResult = "Token tersimpan di Keychain."
                    }
                    .disabled(pastedToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("Selama upload") {
                    Toggle("Jaga layar menyala", isOn: Binding(
                        get: { store.keepScreenOn },
                        set: { store.setKeepScreenOn($0) }))
                    Toggle("Live Activity (Dynamic Island / Lock Screen)", isOn: Binding(
                        get: { store.liveActivityEnabled },
                        set: { store.setLiveActivityEnabled($0) }))
                    Text("Live Activity hanya menampilkan progres — uploadnya tetap di app (foreground). Kalau Live Activity dimatikan di Pengaturan iOS, upload tetap jalan.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Cara kerja (jujur)") {
                    Text("Drive API resumable menerima chunk secara berurutan. Segmen = pembagian file menjadi 1–60 chunk; tiap chunk dikirim satu PUT, server menjawab 308 + Range. Kalau putus, upload lanjut dari byte terakhir yang dikonfirmasi — bukan dari nol, dan bukan paralel. File 6 GB dengan 60 segmen = chunk ±100 MB; kalau jaringanmu sering putus, pakai segmen lebih banyak supaya chunk yang diulang lebih kecil.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Pengaturan")
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Selesai") { dismiss() }
                    }
                }
            }
        }
    }
}
