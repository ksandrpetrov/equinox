import Foundation
@testable import EquinoxKit
let fixtures = ["https://example.org/agenda", "https://zoom.us/j/123456", "https://example.org/report", "https://meet.jit.si/team"].map { URL(string: $0)! }
var hits = 0
var samples: [Int] = []
for run in 0..<10 {
    let start = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<100 {
        for url in fixtures {
            if MeetingProviderRegistry.match(for: url) != nil { hits += 1 }
        }
    }
    if run > 0 { samples.append(Int(DispatchTime.now().uptimeNanoseconds - start) / 400) }
}
precondition(hits == 2000)
print(samples)
