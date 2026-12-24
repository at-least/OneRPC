import Foundation
import Testing

/// The processor's time that work takes. A bound of time is held against it, as a clock on the wall measures how busy the
/// machine is too: beside other work it told ten times and more of what the same test had taken alone. The time is that
/// of the thread this is called on, which the work does not leave, as it is not async.
func processorTime(of work: () -> Void) throws -> Duration {
  func spent() throws -> Duration {
    var time = timespec()
    try #require(unsafe clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
    return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
  }
  let start = try spent()
  work()
  return try spent() - start
}
