package dates

/** An exception of another's library, outside the packages whose names the app keeps. */
class UnreadableDate(text: String) : Exception("no date: $text")
