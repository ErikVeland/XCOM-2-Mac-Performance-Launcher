import Foundation
func selfTest()throws {
    func expect(_ condition:Bool,_ label:String)throws{if !condition{try fail("FAIL: "+label)};print("PASS: "+label)}
    var fixture=Data([1,2,3,4])
    try checkedReplace(&fixture,1,[2,3],[5,6])
    try expect(fixture==Data([1,5,6,4]),"exact replacement")
    do {try checkedReplace(&fixture,1,[2,3],[0,0]);try fail("unexpected replacement")} catch Failure.message(let s){try expect(s.contains("mismatch"),"reject original-byte mismatch")}
    do {_=try patchExecutable(Data([0xcf,0xfa,0xed,0xfe]));try fail("unexpected patch")} catch Failure.message(let s){try expect(s.contains("Unsupported"),"reject unsupported game hash")}
    try expect(callBytes(0x100,0x200)==[0xe8,0xfb,0,0,0],"relative x86 call construction")
    let log="[0296.78] XCom_Maps: , Plot_Test, , 9.91\n[0307.26] Log: --- LOADING MOVIE TIME: 37.2 sec ---\n"
    let m=parseMarkers(log);try expect(m.map==9.91 && m.movie==37.2,"real-style engine log markers")
    let dup=parseMarkers(log+log);try expect(dup.map==nil && dup.movie==nil,"ambiguous markers refused")
    let time=parseMarkers("[0065.43] Log: OnlineEventMgr waited 0.00 seconds")
    try expect(time.map==nil && time.movie==nil,"save checkpoint not confused with menu")
    let quoted=try safeQuote(URL(fileURLWithPath:"/Volumes/Test Folder/\"quote\""))
    try expect(quoted.contains("\\\""),"sandbox path escaping")
    try expect(canonicalPath(URL(fileURLWithPath:"/var"))==canonicalPath(URL(fileURLWithPath:"/private/var")),"physical sandbox path canonicalisation")
    try expect(!beneath(URL(fileURLWithPath:"/tmp/game-other"),URL(fileURLWithPath:"/tmp/game")),"path prefix boundary")
    let policy=try sandboxPolicy(deny:[URL(fileURLWithPath:"/tmp/source")],canary:URL(fileURLWithPath:"/tmp/canary"))
    try expect(policy.contains("deny file-write*") && policy.contains("/tmp/source") && policy.contains("/tmp/canary"),"protect source and isolation canary")
    let flag=CancellationFlag();try flag.check();flag.cancel()
    do {try flag.check();try fail("cancel ignored")} catch Failure.message(let s){try expect(s.contains("cancelled"),"cancel prevents pending launch")}
    let lease=try GameLease()
    do {_=try GameLease();try fail("two concurrent leases allowed")} catch Failure.message(let s){try expect(s.contains("already"),"exclusive launch lease")}
    withExtendedLifetime(lease){}
    // A real isolated helper process against disposable data only; no XCOM launch.
    let root=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("XCOM2Fixture-"+UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:false)
    defer{try? fm.removeItem(at:root)}
    let home=path(root,"Home"),tmp=path(root,"Tmp"),canary=path(root,"canary"),sb=path(root,"fixture.sb")
    try fm.createDirectory(at:home,withIntermediateDirectories:false)
    try fm.createDirectory(at:tmp,withIntermediateDirectories:false)
    try Data("fixture".utf8).write(to:canary)
    try sandboxPolicy(deny:[canary],canary:canary).write(to:sb,atomically:false,encoding:.utf8)
    var env=ProcessInfo.processInfo.environment;env["HOME"]=home.path;env["CFFIXED_USER_HOME"]=home.path;env["TMPDIR"]=tmp.path+"/"
    guard let helper=Bundle.main.executableURL else{try fail("Missing helper executable")}
    try wait("/usr/bin/sandbox-exec",["-f",sb.path,helper.path,"--probe",home.path,tmp.path,canary.path],env:env)
    try expect(try Data(contentsOf:canary)==Data("fixture".utf8),"real isolation probe protects canary and permits private write")
}
