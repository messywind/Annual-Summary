import Foundation
import CoreLocation

// Reads "lat,lon" lines from stdin, outputs JSONL with Apple CLGeocoder Chinese place names
let geocoder = CLGeocoder()
let locale = Locale(identifier: "zh_CN")

var coords: [(Double, Double)] = []
while let line = readLine() {
    let parts = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",")
    if parts.count == 2, let la = Double(parts[0]), let lo = Double(parts[1]) {
        coords.append((la, lo))
    }
}

func cleanCity(_ s: String?) -> String {
    guard var c = s, !c.isEmpty else { return "" }
    for suf in ["特别行政区", "自治区", "市"] {
        if c.hasSuffix(suf) && c.count > suf.count {
            c = String(c.dropLast(suf.count))
        }
    }
    return c
}

DispatchQueue.global().async {
    let sema = DispatchSemaphore(value: 0)
    for (idx, (la, lo)) in coords.enumerated() {
        let key = String(format: "%.3f,%.3f", la, lo)
        let loc = CLLocation(latitude: la, longitude: lo)
        geocoder.reverseGeocodeLocation(loc, preferredLocale: locale) { placemarks, _ in
            var opts: [String] = []
            if let pm = placemarks?.first {
                let city = cleanCity(pm.locality ?? pm.administrativeArea)
                let dist = pm.subLocality ?? ""
                let aoi = pm.areasOfInterest?.first ?? ""
                let street = pm.thoroughfare ?? ""
                let name = pm.name ?? ""

                func add(_ s: String) {
                    let t = s.trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
                    if !t.isEmpty && !opts.contains(t) { opts.append(t) }
                }
                if !aoi.isEmpty {
                    add((!city.isEmpty && !aoi.hasPrefix(city)) ? "\(city) · \(aoi)" : aoi)
                }
                if !name.isEmpty && name.count <= 20 && name != city && name != dist {
                    add((!city.isEmpty && !name.hasPrefix(city)) ? "\(city) · \(name)" : name)
                }
                if !city.isEmpty && !dist.isEmpty && !street.isEmpty && street != dist {
                    add("\(city) · \(dist) · \(street)")
                }
                if !city.isEmpty && !dist.isEmpty && dist != city {
                    add("\(city) · \(dist)")
                } else if !city.isEmpty {
                    add(city)
                }
            }
            let obj: [String: Any] = ["key": key, "primary": opts.first ?? "", "options": Array(opts.prefix(3))]
            if let data = try? JSONSerialization.data(withJSONObject: obj),
               let s = String(data: data, encoding: .utf8) {
                print(s)
                fflush(stdout)
            }
            sema.signal()
        }
        _ = sema.wait(timeout: .now() + 8)
        if idx < coords.count - 1 {
            Thread.sleep(forTimeInterval: 0.15)
        }
    }
    exit(0)
}
RunLoop.main.run()
