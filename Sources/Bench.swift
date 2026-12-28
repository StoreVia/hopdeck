import AppKit

/// `Hopdeck --bench`: times the overlay from "shortcut received" to "frame handed
/// to the window server", using throwaway pins that are never saved.
enum Bench {
    static func run() {
        let store = PinStore(file: nil)
        let apps = (try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: "/System/Applications"), includingPropertiesForKeys: nil)) ?? []
        store.add(apps.filter { $0.pathExtension == "app" }.prefix(20).map(Pin.init(fileURL:)))
        let switcher = Switcher(store: store, actions: PinActions(store: store), onEmpty: {})
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))

        var times: [Double] = []
        for _ in 0..<30 {
            let start = DispatchTime.now().uptimeNanoseconds
            switcher.show()
            CATransaction.flush()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            switcher.hide()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
        let sorted = times.sorted()
        print(String(format: "%d pins, %d shows: first %.2f ms, median %.2f ms, slowest %.2f ms",
                     store.pins.count, times.count, times[0], sorted[sorted.count / 2], sorted.last!))
    }
}
