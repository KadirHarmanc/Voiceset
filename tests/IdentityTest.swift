import Foundation
@main struct VerifyIdentity {
  static func main() {
    let path=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    let result=BrowserIdentity.origin(for:path)
    print(result)
    if CommandLine.arguments.count>2 && result != "chrome-extension://"+CommandLine.arguments[2]+"/" { exit(1) }
  }
}
