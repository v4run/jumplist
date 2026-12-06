/// The one-line name shown for a window under its icon: its alias if it has one; otherwise the
/// app's name, unless the app appears more than once among `items`, where the window's title
/// (or "App #n" for an untitled window) tells them apart.
public func displayName(of item: Item, among items: [Item]) -> String {
  if let alias = item.alias, !alias.isEmpty { return alias }
  guard items.filter({ $0.title == item.title }).count > 1,
    let subtitle = item.subtitle, !subtitle.isEmpty
  else { return item.title }
  return subtitle.hasPrefix("#") ? "\(item.title) \(subtitle)" : subtitle
}
