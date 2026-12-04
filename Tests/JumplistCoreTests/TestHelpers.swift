import Foundation
@testable import JumplistCore

func inst(_ pid: Int32, _ name: String, launched t: Double? = nil, title: String? = nil, bundle: String? = nil) -> Instance {
    Instance(pid: pid, appName: name, bundleID: bundle ?? name,
             launchDate: t.map { Date(timeIntervalSince1970: $0) }, windowTitle: title)
}

func col(_ name: String, _ pids: [Int32], other: Bool = false) -> Column {
    Column(name: name, isOther: other,
           items: pids.map { Item(pid: $0, title: "App\($0)", subtitle: nil, alias: nil) })
}
