#if DEBUG
    import SwiftUI

    extension DownloadsModel {
        /// Plays a whole download without a network, so a person can judge how it looks.
        ///
        /// The file is real and small. It goes where every download goes.
        ///
        /// - Parameters:
        ///   - name: The file name a website would suggest.
        ///   - delay: How long to wait first.
        ///   - seconds: How long the file takes.
        ///   - fails: Whether it stops halfway.
        func rehearse(
            _ name: String = "Bird count 2026.pdf", after delay: Duration = .zero, seconds: Double = 8,
            fails: Bool = false
        ) async {
            guard let address = AddressInput.destination("birds.example") else { return }
            do { try await Task.sleep(for: delay) } catch { return }
            let transfer = FakeFileTransfer(source: address)
            transfer.supportsPause = false
            transfer.value = 0
            transfer.bytes = 0
            receive(transfer)
            guard let file = await transfer.observer?.destination(name: name, mime: "application/pdf") else { return }
            let steps = Int(seconds * 10)
            for step in 1...max(1, steps) {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                transfer.value = Double(step) / Double(steps)
                transfer.bytes = Int64(step) * 1_240_000
                if fails, step == steps / 2 {
                    transfer.observer?.failed(resume: nil)
                    return
                }
            }
            try? Data("%PDF-1.4 rehearsal".utf8).write(to: file)
            transfer.observer?.finished()
        }
    }

    /// Plays downloads for an offline page that asks for them through its title.
    ///
    /// Launch with `-preview-arrival`. Any other launch ignores every title.
    struct FakeDownloadArrival: ViewModifier {
        /// The window’s downloads.
        let model: DownloadsModel
        /// The title of the page on screen, such as “play 3” or “play fail”.
        let cue: String?

        func body(content: Content) -> some View {
            content.onChange(of: cue) {
                guard CommandLine.arguments.contains("-preview-arrival"), let words = cue?.split(separator: " "),
                    words.first == "play"
                else { return }
                let names = ["Bird count 2026.pdf", "Coast map.pdf", "Field guide.pdf"]
                Task {
                    if words.contains("fail") { return await model.rehearse(seconds: 6, fails: true) }
                    for name in names.prefix(words.contains("3") ? 3 : 1) {
                        Task { await model.rehearse(name, seconds: name == names[0] ? 9 : 6) }
                    }
                }
            }
        }
    }
#endif
