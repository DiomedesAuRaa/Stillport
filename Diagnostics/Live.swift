import Foundation
import ImageCaptureCore

@main struct Live {
  static let browser = Browser()
  static func main() {
    browser.message = { print($0) }
    browser.change = { camera, ready in
      guard ready else { exit(1) }
      Task {
        do {
          let ptp = PTP(camera: camera)
          let native = ptp.systemFiles()
          print(native.count, native.first?.path as Any)
          let files = try await ptp.catalog().sorted { $0.size > $1.size }
          print(files.count, Dictionary(grouping: files, by: { $0.kind }).mapValues { $0.count })
          for f in files.prefix(6) { print(f.path, f.size) }
          let root = URL(fileURLWithPath: ".work/validation", isDirectory: true)
          for kind in ["JPG", "CR3", "MP4"] {
            guard let item = files.first(where: { $0.kind == kind && $0.size < UInt32.max }) else {
              continue
            }
            print(item.name, item.size, item.date as Any)
            let url = try item.target(root, tree: true)
            let transfer = Transfer(log: { print($0) })
            for current in [item] + native.filter({ $0.name == item.name }) {
              let start = Date()
              let result = try await transfer.run(current, to: url)
              print(result, Date().timeIntervalSince(start))
            }
          }
        } catch {
          print(error)
          exit(1)
        }
        exit(0)
      }
    }
    browser.start()
    RunLoop.main.run()
  }
}
