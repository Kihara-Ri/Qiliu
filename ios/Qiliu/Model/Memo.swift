/// 记住最近一次的结果。播放状态每秒刷新几次，上万个频道的合并不能跟着重算。
@MainActor
final class Memo<Key: Equatable, Value> {
  private var last: (key: Key, value: Value)?

  func callAsFunction(_ key: Key, _ make: () -> Value) -> Value {
    if let last, last.key == key { return last.value }
    let value = make()
    last = (key, value)
    return value
  }
}
