import Foundation
@testable import JumplistCore

func k(_ pid: Int32, _ w: UInt32? = nil) -> WindowKey { WindowKey(pid: pid, windowID: w) }

func inst(_ pid: Int32, _ name: String, window: UInt32? = nil, launched t: Double? = nil, title: String? = nil, bundle: String? = nil) -> Instance {
    Instance(key: k(pid, window), appName: name, bundleID: bundle ?? name,
             launchDate: t.map { Date(timeIntervalSince1970: $0) }, windowTitle: title)
}

func col(_ name: String, _ keys: [WindowKey], other: Bool = false, number: Int? = nil) -> Column {
    Column(name: name, isOther: other,
           items: keys.map { Item(key: $0, title: "App\($0.pid)", subtitle: nil, alias: nil) },
           number: number)
}

func book(_ keys: [WindowKey]) -> LabelBook {
    var b = LabelBook()
    b.sync(keys)
    return b
}
