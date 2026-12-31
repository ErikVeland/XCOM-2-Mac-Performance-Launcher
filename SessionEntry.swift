import Foundation
@main struct SessionEntry {
    static func main(){
        do {
            guard CommandLine.arguments.count==2 else{try fail("Game Mode session requires a launcher-owned request.")}
            try runGameSessionEntry(URL(fileURLWithPath:CommandLine.arguments[1]))
        }catch{fputs("SESSION REFUSED: "+error.localizedDescription+"\n",stderr);exit(2)}
    }
}
