import Foundation
import Testing

/// What the processor has spent so far on the thread this is called on, and which thread that is. A bound of time is held
/// against it, as a clock on the wall measures how busy the machine is too: beside other work it told ten times and more
/// of what the same test had taken alone. Two readings tell a time only where they are of one thread. The
/// Thread itself is given, as its address alone may be a later thread's once it is gone.
func processorTime() throws -> (spent: Duration, thread: Thread) {
  var time = timespec()
  try #require(unsafe clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0)
  return (.seconds(time.tv_sec) + .nanoseconds(time.tv_nsec), Thread.current)
}

/// What work gives, and the processor's time it took. Neither oneRPCAnswer nor a client's function waits for anything
/// where no handler and no send does, so it ends on the thread it began on. Work that waits and comes back to its thread is
/// not seen here, and its time would hold what the thread did for others meanwhile: so none that waits is timed.
func timed<Result>(_ work: () async throws -> Result) async throws -> (Result, Duration) {
  let start = try processorTime()
  let result = try await work()
  let end = try processorTime()
  try #require(
    end.thread === start.thread,
    "the work went on on another thread, so its time is not known; time work that waits for nothing, or run it on a Thread of its own, as manyTimesDeepInABodyAreReadInATimeThatGrowsWithItsSizeAlone does"
  )
  return (result, end.spent - start.spent)
}
