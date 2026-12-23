enum ListNotes: Get {
  struct Output {
    var notes: [String]
  }
}

enum Wake: Get {
  struct Output {}
}

enum CountNotes: SignedOut {
  struct Input {}

  struct Output {
    var count: Int
  }
}

enum SignIn: SignedOut {
  struct Input {
    var name: String
  }

  struct Output {
    var token: String
  }
}

struct ErrorBody: Error {
  var code: String
}
