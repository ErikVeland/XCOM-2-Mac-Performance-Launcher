import Foundation
import AppKit
import Darwin

let gameSessionID="org.xcom2performance.launcher.session"
let gameSessionName="XCOM 2 Game Session.app"
func lockPath(_ name:String)->URL{URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent(name)}
let mainLeaseName="org.xcom2performance.launcher.lock"
let sessionLeaseName="org.xcom2performance.launcher.session.lock"
func openSessionLock()throws->Int32 {
    let fd=Darwin.open(lockPath(sessionLeaseName).path,O_CREAT|O_RDWR|O_NOFOLLOW,mode_t(S_IRUSR|S_IWUSR))
    guard fd>=0 else{try fail("Cannot establish the private game session lock.")};return fd
}
func ensureNoSession()throws {
    let fd=try openSessionLock();defer{Darwin.close(fd)}
    guard flock(fd,LOCK_EX|LOCK_NB)==0 else{try fail("A Game Mode session is still running. Quit XCOM 2 normally first.")}
    flock(fd,LOCK_UN)
}
func waitForSessionRelease()throws {
    let fd=try openSessionLock();defer{Darwin.close(fd)}
    while flock(fd,LOCK_EX|LOCK_NB) != 0 {
        guard errno==EWOULDBLOCK || errno==EAGAIN else{try fail("Cannot confirm the private game session has ended. Renderer recovery is deferred.")}
        Thread.sleep(forTimeInterval:0.2)
    }
    flock(fd,LOCK_UN)
}
func sessionHelper(_ bundle:Bundle = .main)->URL{path(bundle.bundleURL,"Contents/Helpers/"+gameSessionName)}
func supportsGameModeSession()->Bool {
    #if arch(arm64)
    if #available(macOS 26.0,*){return fm.fileExists(atPath:path(sessionHelper(),"Contents/MacOS/SessionEntry").path)}
    #endif
    return false
}
func actualExitStatus(_ status:Int)->Int32 {
    let signal=status & 0x7f
    return Int32(signal==0 ? ((status >> 8) & 0xff) : 128+signal)
}
final class SessionExitMonitor {
    let fd:Int32
    init(pid:Int32)throws {
        let opened=kqueue();guard opened>=0 else{try fail("Unable to create game session exit monitor.")}
        var change=kevent64_s();change.ident=UInt64(pid);change.filter=Int16(EVFILT_PROC);change.flags=UInt16(EV_ADD|EV_ENABLE|EV_ONESHOT);change.fflags=UInt32(NOTE_EXIT)|UInt32(NOTE_EXITSTATUS)
        guard Darwin.kevent64(opened,&change,1,nil,0,0,nil)==0 else{Darwin.close(opened);try fail("Cannot observe the game session's real exit status. Game not started.")}
        fd=opened
    }
    deinit{Darwin.close(fd)}
    func wait()throws->Int32 {
        var event=kevent64_s()
        while true {
            let count=Darwin.kevent64(fd,nil,0,&event,1,0,nil)
            if count<0 && errno==EINTR{continue}
            guard count==1,event.flags & UInt16(EV_ERROR)==0,event.fflags & UInt32(NOTE_EXIT) != 0,event.fflags & UInt32(NOTE_EXITSTATUS) != 0 else{try fail("Game session exit status could not be confirmed.")}
            return actualExitStatus(Int(event.data))
        }
    }
}
struct GameSessionRequest:Codable {
    let game:String,support:String,destination:String,nonce:String,policy:String,policyHash:String,log:String,metalLog:String
    let skipIntro:Bool,showHUD:Bool
}
struct ValidatedGameSession {
    let request:GameSessionRequest,profile:PlayProfile,directory:URL,requestFile:URL,policy:URL,log:URL,metalLog:URL
    var ready:URL{path(directory,"ready.json")}
    var go:URL{path(directory,"go")}
}
struct SessionReady:Codable{let pid:Int32,nonce:String}
func UUIDSuffix(_ s:String,prefix:String,suffix:String="")->Bool {
    guard s.hasPrefix(prefix),s.hasSuffix(suffix),s.count>prefix.count+suffix.count else{return false}
    return UUID(uuidString:String(s.dropFirst(prefix.count).dropLast(suffix.count))) != nil
}
func sessionProtections(_ dir:URL)->[URL]{[dir,lockPath(mainLeaseName),lockPath(sessionLeaseName)]}
func createSessionDirectory(_ p:PlayProfile)throws->URL {
    let dir=path(p.root,"GameSession-"+UUID().uuidString)
    try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]);return dir
}
func validateGameSession(_ input:URL,full:Bool)throws->ValidatedGameSession {
    try file(input)
    let attributes=try fm.attributesOfItem(atPath:input.path)
    guard let size=attributes[.size] as? NSNumber,size.intValue<=65536,let owner=attributes[.ownerAccountID] as? NSNumber,owner.uint32Value==getuid() else{try fail("Session request size or ownership invalid.")}
    let request=try JSONDecoder().decode(GameSessionRequest.self,from:Data(contentsOf:input))
    guard UUID(uuidString:request.nonce) != nil else{try fail("Invalid private session identifier.")}
    let raw=PlayInputs(game:URL(fileURLWithPath:request.game),support:URL(fileURLWithPath:request.support),destination:URL(fileURLWithPath:request.destination))
    let i=full ? try PlayEngine.validateInputs(raw):raw.canonicalised
    let p=try PlayEngine.profile(i)
    try PlayEngine.checkOwner(p)
    let dir=path(p.root,"GameSession-"+request.nonce)
    guard canonicalPath(input)==canonicalPath(dir)+"/request.json",canonicalPath(dir)==canonicalPath(p.root)+"/GameSession-"+request.nonce else{try fail("Session request is outside the owned profile.")}
    try directory(dir)
    let dirAttributes=try fm.attributesOfItem(atPath:dir.path)
    guard let owner=dirAttributes[.ownerAccountID] as? NSNumber,owner.uint32Value==getuid(),let mode=dirAttributes[.posixPermissions] as? NSNumber,mode.intValue & 0o077==0 else{try fail("Session control directory is not private and owned.")}
    let policy=URL(fileURLWithPath:request.policy),log=URL(fileURLWithPath:request.log),metal=URL(fileURLWithPath:request.metalLog)
    func child(_ url:URL,prefix:String,suffix:String="")->Bool{canonicalPath(url)==canonicalPath(p.root)+"/"+url.lastPathComponent && UUIDSuffix(url.lastPathComponent,prefix:prefix,suffix:suffix)}
    guard child(policy,prefix:"launch-sandbox-",suffix:".sb"),child(log,prefix:"game-",suffix:".log"),child(metal,prefix:"Metal-") else{try fail("Session control or log path is outside the owned profile.")}
    try file(policy);try file(log);try directory(metal)
    let expected=try sandboxPolicy(deny:PlayEngine.protectedPaths(p)+[policy]+sessionProtections(dir),canary:p.canary)
    guard try Data(contentsOf:policy)==Data(expected.utf8),try hashFile(policy)==request.policyHash else{try fail("Session isolation policy differs from the verified private profile.")}
    if full {
        try PlayEngine.verifyProfile(p)
        let current=try Data(contentsOf:path(p.home,gameSupportRelative+"/Preferences Data"))
        guard try preferenceState(current).0 == .on else{try fail("Metal preference was not applied in the private game profile.")}
    }
    return ValidatedGameSession(request:request,profile:p,directory:dir,requestFile:input,policy:policy,log:log,metalLog:metal)
}
func makeGameSessionRequest(_ p:PlayProfile,directory dir:URL,policy:URL,log:URL,metalLog:URL,skipIntro:Bool,showHUD:Bool)throws->URL {
    let nonce=String(dir.lastPathComponent.dropFirst("GameSession-".count))
    let r=GameSessionRequest(game:p.inputs.game.path,support:p.inputs.support.path,destination:p.inputs.destination.path,nonce:nonce,policy:policy.path,policyHash:try hashFile(policy),log:log.path,metalLog:metalLog.path,skipIntro:skipIntro,showHUD:showHUD)
    let f=path(dir,"request.json");try JSONEncoder().encode(r).write(to:f,options:.withoutOverwriting);try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:f.path);return f
}
func executableAtPID(_ pid:Int32)->String? {
    var buf=[CChar](repeating:0,count:4*Int(MAXPATHLEN))
    let n=proc_pidpath(pid,&buf,UInt32(buf.count));return n>0 ? String(cString:buf):nil
}
func appendSessionDiagnostic(_ message:String,to log:URL) {
    guard let handle=try? FileHandle(forWritingTo:log) else{return}
    defer{try? handle.close()}
    _=try? handle.seekToEnd();try? handle.write(contentsOf:Data((message+"\n").utf8))
}
func runGameSessionMonitor(_ request:URL)throws->Int32 {
    let s=try validateGameSession(request,full:false),helper=sessionHelper(),exe=path(helper,"Contents/MacOS/SessionEntry")
    try file(exe)
    // Do not ask launchd/xpcproxy to open external-volume game logs while starting the helper.
    // The independently signed helper opens its verified private game log itself before readiness.
    let spool=path(URL(fileURLWithPath:NSTemporaryDirectory()),"XCOMSessionBootstrap-"+UUID().uuidString)
    try fm.createDirectory(at:spool,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer{try? fm.removeItem(at:spool)}
    let helperOut=path(spool,"stdout.log"),helperErr=path(spool,"stderr.log")
    let open=Process(),err=Pipe();open.executableURL=URL(fileURLWithPath:"/usr/bin/open");open.arguments=["-n","--stdout",helperOut.path,"--stderr",helperErr.path,helper.path,"--args",request.path]
    open.standardOutput=FileHandle.nullDevice;open.standardError=err
    try open.run()
    let openError=String(decoding:err.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    open.waitUntilExit()
    func bootstrapError()->String{((try? String(contentsOf:helperErr,encoding:.utf8)) ?? "").trimmingCharacters(in:.whitespacesAndNewlines)}
    guard open.terminationStatus==0 else{
        let detail="LaunchServices status \(open.terminationStatus): \(openError). Helper: \(bootstrapError())"
        appendSessionDiagnostic(detail,to:s.log)
        try fail("Game Mode session could not be opened. "+detail)
    }
    let deadline=Date().addingTimeInterval(30)
    while !fm.fileExists(atPath:s.ready.path) && Date()<deadline{
        let detail=bootstrapError()
        if detail.contains("SESSION REFUSED:"){appendSessionDiagnostic(detail,to:s.log);try fail(detail)}
        Thread.sleep(forTimeInterval:0.1)
    }
    guard fm.fileExists(atPath:s.ready.path) else{
        let detail="Game Mode helper did not reach its start barrier. "+bootstrapError()
        appendSessionDiagnostic(detail,to:s.log);try fail(detail)
    }
    try file(s.ready)
    let ready=try JSONDecoder().decode(SessionReady.self,from:Data(contentsOf:s.ready))
    guard ready.nonce==s.request.nonce,ready.pid>1,let actual=executableAtPID(ready.pid),canonicalPath(URL(fileURLWithPath:actual))==canonicalPath(exe) else{try fail("Game Mode helper identity could not be verified. No game started.")}
    let monitor=try SessionExitMonitor(pid:ready.pid)
    guard !fm.fileExists(atPath:s.go.path) else{try fail("Session start barrier has already been used.")}
    try Data(s.request.nonce.utf8).write(to:s.go,options:.atomic)
    let status=try monitor.wait()
    appendSessionDiagnostic("Game Mode session exited with status \(status).",to:s.log)
    return status
}
func execArguments(_ args:[String])throws->Never {
    guard !args.isEmpty else{try fail("Empty session command.")}
    let cargs=args.map{strdup($0)}+[nil]
    defer{for p in cargs{if let p{free(p)}}}
    guard cargs.dropLast().allSatisfy({$0 != nil}) else{try fail("Cannot allocate game session arguments.")}
    var v=cargs
    execv(args[0],&v)
    try fail("Game session could not enter the verified sandbox.")
}
func runGameSessionEntry(_ request:URL)throws->Never {
    let s=try validateGameSession(request,full:true)
    let own=Bundle.main.bundleURL,outer=own.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard own.lastPathComponent==gameSessionName,Bundle.main.bundleIdentifier==gameSessionID,let parent=Bundle(url:outer),parent.bundleIdentifier=="org.xcom2performance.launcher" else{try fail("Unexpected Game Mode helper bundle identity.")}
    let accelerator=try MetalAccelerator.require(bundle:parent)
    // Refuse standalone helper invocations. The launcher must already hold its main lease.
    let mainFD=Darwin.open(lockPath(mainLeaseName).path,O_RDONLY|O_NOFOLLOW)
    guard mainFD>=0 else{try fail("Launcher lease is missing.")}
    let lockResult=flock(mainFD,LOCK_EX|LOCK_NB),lockError=errno;Darwin.close(mainFD)
    guard lockResult != 0,lockError==EWOULDBLOCK || lockError==EAGAIN else{try fail("Launcher lease is not held.")}
    let ownFD=try openSessionLock()
    guard flock(ownFD,LOCK_EX|LOCK_NB)==0,fcntl(ownFD,F_SETFD,0)==0 else{Darwin.close(ownFD);try fail("Could not carry the exclusive session lease across exec.")}
    // The helper opens the verified private log itself, not launchd. Append without following a link.
    let logFD=Darwin.open(s.log.path,O_WRONLY|O_APPEND|O_NOFOLLOW)
    guard logFD>=0 else{try fail("Cannot open the private game diagnostic log.")}
    guard dup2(logFD,STDOUT_FILENO)>=0,dup2(logFD,STDERR_FILENO)>=0 else{Darwin.close(logFD);try fail("Cannot attach game diagnostics.")}
    if logFD>STDERR_FILENO{Darwin.close(logFD)}
    // Keep the guard descriptor open across both execs; kernel releases it when the game exits.
    let ready=SessionReady(pid:getpid(),nonce:s.request.nonce)
    guard !fm.fileExists(atPath:s.ready.path) else{try fail("Game Mode helper was already started.")}
    try JSONEncoder().encode(ready).write(to:s.ready,options:.atomic)
    let deadline=Date().addingTimeInterval(35)
    while !fm.fileExists(atPath:s.go.path) && Date()<deadline{Thread.sleep(forTimeInterval:0.05)}
    try file(s.go)
    guard try Data(contentsOf:s.go)==Data(s.request.nonce.utf8) else{try fail("Game Mode session start barrier invalid.")}
    guard try Data(contentsOf:s.policy)==Data((try sandboxPolicy(deny:PlayEngine.protectedPaths(s.profile)+[s.policy]+sessionProtections(s.directory),canary:s.profile.canary)).utf8) else{try fail("Session sandbox policy changed before exec.")}
    try ensureGameClosed()
    // Restore the exact process-local environment after LaunchServices, just before same-PID sandbox exec.
    let inherited=ProcessInfo.processInfo.environment
    for key in inherited.keys where key.hasPrefix("DYLD_") || key.hasPrefix("MTL_"){unsetenv(key)}
    guard setenv("HOME",s.profile.home.path,1)==0,setenv("CFFIXED_USER_HOME",s.profile.home.path,1)==0,setenv("TMPDIR",s.profile.tmp.path+"/",1)==0 else{try fail("Cannot establish private game process environment.")}
    if s.request.showHUD{guard setenv("MTL_HUD_ENABLED","1",1)==0 else{try fail("Cannot establish process-local HUD option.")}}
    guard chdir(s.profile.optimised.deletingLastPathComponent().path)==0 else{try fail("Private game working directory unavailable.")}
    _=dup2(STDOUT_FILENO,STDERR_FILENO)
    print("Game Mode session: same-PID verified sandbox handoff.");fflush(stdout)
    let command=try accelerator.command(executable:path(s.profile.optimised,binaryRelative),logDirectory:s.metalLog)+startupArguments(s.request.skipIntro)
    try execArguments(["/usr/bin/sandbox-exec","-f",s.policy.path]+command)
}
