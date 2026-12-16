import SwiftUI

/// Logo di dalam app: segitiga gaya Drive + panah upload, digambar
/// dengan Path (tanpa aset gambar, jadi tidak ada file biner di repo).
struct DriveLogoView: View {
    var size: CGFloat = 64

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                RoundedRectangle(cornerRadius: w * 0.22)
                    .fill(Color(red: 0.04, green: 0.09, blue: 0.28))
                // Segitiga: tiga sisi, tiga warna Drive.
                Path { p in
                    p.move(to: CGPoint(x: w * 0.18, y: h * 0.78))
                    p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.22))
                }
                .stroke(Color(red: 0.98, green: 0.74, blue: 0.02), lineWidth: w * 0.10)
                Path { p in
                    p.move(to: CGPoint(x: w * 0.5, y: h * 0.22))
                    p.addLine(to: CGPoint(x: w * 0.82, y: h * 0.78))
                }
                .stroke(Color(red: 0.20, green: 0.66, blue: 0.33), lineWidth: w * 0.10)
                Path { p in
                    p.move(to: CGPoint(x: w * 0.82, y: h * 0.78))
                    p.addLine(to: CGPoint(x: w * 0.18, y: h * 0.78))
                }
                .stroke(Color(red: 0.26, green: 0.52, blue: 0.96), lineWidth: w * 0.10)
                // Panah upload putih.
                Path { p in
                    p.move(to: CGPoint(x: w * 0.5, y: h * 0.30))
                    p.addLine(to: CGPoint(x: w * 0.63, y: h * 0.46))
                    p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.46))
                    p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.68))
                    p.addLine(to: CGPoint(x: w * 0.44, y: h * 0.68))
                    p.addLine(to: CGPoint(x: w * 0.44, y: h * 0.46))
                    p.addLine(to: CGPoint(x: w * 0.37, y: h * 0.46))
                    p.closeSubpath()
                }
                .fill(Color.white)
            }
        }
        .frame(width: size, height: size)
    }
}
