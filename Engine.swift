import Foundation
import CryptoKit
import AppKit
import Darwin

enum Failure: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s)=self{return s};return "Unavailable" }
}
let fm=FileManager.default
let binaryRelative="Contents/MacOS/XCOM 2 WotC"
let gameSupportRelative="Library/Application Support/Feral Interactive/XCOM 2 WotC"
let campaignRelative="VFS/Local/my games/XCOM2 War of the Chosen/XComGame"
let verifiedOriginal="850bd43e4cc3b6ef88ecde7ab7e2d80e87023bf3485d8beedad97a65654f9ef3"
let verifiedPatched="660f902509cb9ea8b2fe14b3b843ac8b46b59836828a139747016ea6d0b8a769"
let gib:UInt64=1073741824
let minimumScratch:UInt64=150*gib
func fail(_ s:String) throws -> Never {throw Failure.message(s)}
func hash(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
func hashFile(_ url:URL)throws->String {
    let f=try FileHandle(forReadingFrom:url);defer{try? f.close()}
    var h=SHA256()
    while let chunk=try f.read(upToCount:1024*1024),!chunk.isEmpty {h.update(data:chunk)}
    return h.finalize().map{String(format:"%02x",$0)}.joined()
}
func beneath(_ path:URL,_ root:URL)->Bool {
    let p=canonicalPath(path),r=canonicalPath(root)
    return p==r || p.hasPrefix(r+"/")
}
func directory(_ p:URL)throws {
    let physical=URL(fileURLWithPath:canonicalPath(p),isDirectory:true)
    let values=try physical.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
    guard values.isDirectory==true,values.isSymbolicLink != true else {try fail("Missing or unsupported symbolic-link directory: "+p.lastPathComponent)}
}
func file(_ p:URL)throws {
    let values=try p.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
    guard values.isRegularFile==true,values.isSymbolicLink != true else{try fail("Missing regular file: "+p.lastPathComponent)}
}
func path(_ u:URL,_ rel:String)->URL {u.appendingPathComponent(rel)}
func canonicalURL(_ u:URL)->URL {URL(fileURLWithPath:canonicalPath(u),isDirectory:true)}
func defaultSupport()->URL {canonicalURL(path(fm.homeDirectoryForCurrentUser,gameSupportRelative))}
func steamHome()->URL {path(fm.homeDirectoryForCurrentUser,"Library/Application Support/Steam")}
func steamLibraries()->[URL] {
    var values=[steamHome()]
    let raw=try? String(contentsOf:path(steamHome(),"steamapps/libraryfolders.vdf"),encoding:.utf8)
    let regex=try! NSRegularExpression(pattern:#""path"\s+"([^"]+)""#)
    if let raw {
        for m in regex.matches(in:raw,range:NSRange(raw.startIndex...,in:raw)) {
            if let r=Range(m.range(at:1),in:raw) {
                values.append(URL(fileURLWithPath:String(raw[r]).replacingOccurrences(of:"\\\\",with:"\\")))
            }
        }
    }
    return Array(Set(values.map{$0.resolvingSymlinksInPath().standardizedFileURL})).sorted{$0.path<$1.path}
}
func discoverGame()->URL? {
    let candidates=steamLibraries().map{path($0,"steamapps/common/XCOM 2/XCOM 2 WotC.app")}
    return candidates.first{fm.fileExists(atPath:path($0,binaryRelative).path)}.map{canonicalURL($0)}
}
func storedGameOrDiscover()->URL? {
    if let saved=UserDefaults.standard.string(forKey:"selectedGamePath") {
        let url=URL(fileURLWithPath:saved,isDirectory:true)
        if fm.fileExists(atPath:path(url,binaryRelative).path){return canonicalURL(url)}
    }
    return discoverGame()
}
func sourceSaves(_ support:URL)->[URL] {
    let folder=path(support,campaignRelative+"/SaveData")
    guard let files=try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey]) else{return []}
    return files.filter {
        let n=$0.lastPathComponent.lowercased()
        let v=try? $0.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        return n.hasPrefix("save_") && !n.contains("ironman") && v?.isRegularFile==true && v?.isSymbolicLink != true
    }.sorted {
        let a=(try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let b=(try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return a==b ? $0.lastPathComponent>$1.lastPathComponent : a>b
    }
}
// 31-byte, hash-pinned RequestResources performance patch. No other executable is accepted.
func callBytes(_ site:Int,_ target:Int)->[UInt8] {
    let v=UInt32(bitPattern:Int32(target-site-5))
    return [0xe8,UInt8(truncatingIfNeeded:v),UInt8(truncatingIfNeeded:v>>8),UInt8(truncatingIfNeeded:v>>16),UInt8(truncatingIfNeeded:v>>24)]
}
func checkedReplace(_ bytes:inout Data,_ offset:Int,_ old:[UInt8],_ new:[UInt8])throws {
    guard old.count==new.count,offset>=0,offset+old.count<=bytes.count,Array(bytes[offset..<offset+old.count])==old else{try fail("Patch location mismatch. The game is not changed.")}
    bytes.replaceSubrange(offset..<offset+old.count,with:new)
}
func patchExecutable(_ original:Data)throws->Data {
    guard hash(original)==verifiedOriginal,original.prefix(4)==Data([0xcf,0xfa,0xed,0xfe]) else{try fail("Unsupported XCOM 2 executable. Only the verified Feral WOTC 1.3.2 Steam build is supported.")}
    var data=original
    let cave=0xd13113,copy=0xa4450
    try checkedReplace(&data,cave,[0x66,0x66,0x66,0x66,0x2e,0x0f,0x1f,0x84,0,0,0,0,0],[0x0f,0x10,0x07,0x0f,0x10,0x0e,0x0f,0x11,0x0f,0x0f,0x11,0x06,0xc3])
    for site in [0xd13173,0xd131ae,0xd1329a,0xd132d6,0xd1337e,0xd133b7] {
        try checkedReplace(&data,site,callBytes(site,copy),callBytes(site,cave))
    }
    guard hash(data)==verifiedPatched,data.count==original.count else{try fail("Patched executable hash mismatch. Refusing to launch.")}
    return data
}
func process(_ executable:String,_ args:[String],env:[String:String]?=nil,working:URL?=nil,output:Any?=nil)throws->Process {
    let p=Process();p.executableURL=URL(fileURLWithPath:executable);p.arguments=args
    if let env{p.environment=env};if let working{p.currentDirectoryURL=working}
    if let output{p.standardOutput=output;p.standardError=output}
    try p.run();return p
}
func wait(_ executable:String,_ args:[String],env:[String:String]?=nil,working:URL?=nil)throws {
    let p=Process();p.executableURL=URL(fileURLWithPath:executable);p.arguments=args
    if let env{p.environment=env};if let working{p.currentDirectoryURL=working}
    let errorPipe=Pipe();p.standardOutput=FileHandle.nullDevice;p.standardError=errorPipe
    try p.run()
    let detail=String(decoding:errorPipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    p.waitUntilExit()
    guard p.terminationStatus==0 else{try fail("System operation failed ("+URL(fileURLWithPath:executable).lastPathComponent+"). "+String(detail.prefix(600))+" No original data altered.")}
}
func ensureGameClosed()throws {
    let p=try process("/usr/bin/pgrep",["-x","XCOM 2 WotC"],output:FileHandle.nullDevice)
    p.waitUntilExit()
    guard p.terminationStatus==1 else{try fail("Quit the running XCOM 2 game first.")}
    let running=NSWorkspace.shared.runningApplications
    guard !running.contains(where:{$0.bundleIdentifier=="com.feralinteractive.xcom2"}) else{try fail("Quit XCOM 2 first.")}
}
struct Record:Equatable {
    let kind:String
    let content:String
    let bytes:UInt64
    let mode:Int
}
func tree(_ root:URL,allowedLinks:[URL],hashFiles:Bool=true)throws->[String:Record] {
    let keys:Set<URLResourceKey>=[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
    var result=[String:Record]()
    func walk(_ dir:URL,_ prefix:String)throws {
        for item in try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:Array(keys),options:[]) {
            let key=prefix+item.lastPathComponent
            let v=try item.resourceValues(forKeys:keys)
            if v.isSymbolicLink==true {
                let to=try fm.destinationOfSymbolicLink(atPath:item.path)
                let resolved=item.resolvingSymlinksInPath()
                guard allowedLinks.contains(where:{beneath(resolved,$0)}) else{try fail("Unsupported symbolic link in the local data. Move linked mods into the Steam Workshop library or use the original game without them.")}
                result[key]=Record(kind:"link",content:to,bytes:0,mode:0)
            } else if v.isDirectory==true {
                result[key]=Record(kind:"dir",content:"",bytes:0,mode:0)
                try walk(item,key+"/")
            } else if v.isRegularFile==true {
                let mode=(try fm.attributesOfItem(atPath:item.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
                result[key]=Record(kind:"file",content:hashFiles ? try hashFile(item):"",bytes:UInt64(max(0,v.fileSize ?? 0)),mode:mode)
            } else {try fail("Unsupported special file in the game profile.")}
        }
    }
    try directory(root);try walk(root,"")
    return result
}
// macOS seatbelt compares the physical path, not Foundation's /var or /tmp aliases.
func canonicalPath(_ url:URL)->String {
    let u=url.standardizedFileURL
    if let resolved=u.path.withCString({Darwin.realpath($0,nil)}) {
        defer{free(resolved)}
        return String(cString:resolved)
    }
    if u.path=="/"{return "/"}
    let parent=canonicalPath(u.deletingLastPathComponent())
    return (parent=="/" ? "" : parent)+"/"+u.lastPathComponent
}
func safeQuote(_ p:URL)throws->String {
    let s=canonicalPath(p)
    guard !s.contains("\n"),!s.contains("\r"),!s.contains("\0") else{try fail("Unsupported path characters.")}
    return "\""+s.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")+"\""
}
func sandboxPolicy(deny:[URL],canary:URL)throws->String {
    let objects=try Array(Set(deny.map{$0.resolvingSymlinksInPath().standardizedFileURL})).map{" (subpath "+(try safeQuote($0))+")"}.sorted().joined(separator:"\n")
    return "(version 1)\n(allow default)\n(deny file-write*\n"+objects+"\n (literal "+(try safeQuote(canary))+")\n)\n"
}
func canaryProbe(home:URL,tmp:URL,canary:URL)throws {
    guard canonicalPath(URL(fileURLWithPath:NSHomeDirectory()))==canonicalPath(home) else{try fail("Private Foundation home was not honoured.")}
    let data=try Data(contentsOf:canary)
    if let handle=try? FileHandle(forWritingTo:canary) {try? handle.close();try fail("Write protection could not be verified.")}
    guard try Data(contentsOf:canary)==data else{try fail("Isolation check changed unexpectedly.")}
    let probe=tmp.appendingPathComponent("preflight-"+UUID().uuidString)
    try Data("ok".utf8).write(to:probe,options:.withoutOverwriting)
    try fm.removeItem(at:probe)
}

struct Inputs {
    func canonicalised()->Inputs {
        Inputs(game:canonicalURL(game),support:canonicalURL(support),save:URL(fileURLWithPath:canonicalPath(save)),destination:canonicalURL(destination))
    }
    var game:URL
    var support:URL
    var save:URL
    var destination:URL
    var gameRoot:URL{game.deletingLastPathComponent()}
    var library:URL{gameRoot.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()}
    var binary:URL{path(game,binaryRelative)}
    var data:URL{path(gameRoot,"XCOM2Data")}
}
final class CancellationFlag: @unchecked Sendable {
    private let mutex=NSLock()
    private var value=false
    func cancel(){mutex.lock();value=true;mutex.unlock()}
    func check()throws{mutex.lock();let stopped=value;mutex.unlock();if stopped{try fail("Benchmark cancelled. No game was started.")}}
}
final class GameLease {
    private let fd:Int32
    init() throws {
        let lock=URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("org.xcom2performance.launcher.lock")
        let handle=Darwin.open(lock.path,O_CREAT|O_RDWR|O_NOFOLLOW,mode_t(S_IRUSR|S_IWUSR))
        guard handle>=0 else{try fail("Cannot establish the exclusive launch lock.")}
        guard flock(handle,LOCK_EX|LOCK_NB)==0 else{Darwin.close(handle);try fail("Another launcher test is already starting or running.")}
        fd=handle
    }
    deinit{flock(fd,LOCK_UN);Darwin.close(fd)}
}
struct RunningTrial {
    let process:Process
    let lease:GameLease
}
struct Trial {
    let name:String
    let directory:URL
    let app:URL
    let home:URL
    let tmp:URL
    let policy:URL
    let policyHash:String
    let logs:URL
    let executableHash:String
    let manifest:[String:Record]
}
struct Session {
    let directory:URL
    let inputs:Inputs
    let trials:[String:Trial]
    let canary:URL
    let mods:Int
    let modDigest:String
    let skipIntro:Bool
    let saveHash:String
}
func benchmarkSpaceAccepted(available:UInt64,boot:UInt64,estimated:UInt64)->Bool {
    let (required,overflow)=estimated.addingReportingOverflow(10*gib)
    return !overflow && boot>=40*gib && available>=minimumScratch && available>=required
}
enum BenchmarkEngine {
    static func storage(_ destination:URL)throws->UInt64 {
        try directory(destination)
        let v=try destination.resourceValues(forKeys:[.volumeIsLocalKey,.volumeLocalizedFormatDescriptionKey,.volumeAvailableCapacityKey])
        guard v.volumeIsLocal==true,v.volumeLocalizedFormatDescription?.lowercased().contains("apfs")==true,let n=v.volumeAvailableCapacity,n>=0 else{try fail("Use a writable local APFS volume for benchmark copies.")}
        return UInt64(n)
    }
    static func checkSpace(_ destination:URL,estimated:UInt64=0)throws {
        let available=try storage(destination)
        let boot=(try URL(fileURLWithPath:"/").resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? 0
        guard UInt64(max(0,boot))>=40*gib else{try fail("At least 40 GiB internal free space is required.")}
        guard benchmarkSpaceAccepted(available:available,boot:UInt64(max(0,boot)),estimated:estimated) else{try fail(String(format:"Benchmark requires at least 150 GiB free on the destination volume. %.1f GiB currently available.",Double(available)/Double(gib)))}
    }
    static func prepare(_ raw:Inputs,compare:GameProfile,mods:ModSelection,skipIntro:Bool,cancel:CancellationFlag,allocated:@escaping(URL)->Void,progress:@escaping(String)->Void)throws->Session {
        let i=raw.canonicalised()
        guard compare != .stock else{try fail("Choose an optimised comparison profile.")}
        if compare == .metal{_=try MetalAccelerator.require()}
        try cancel.check();try ensureGameClosed()
        try directory(i.game);try directory(i.gameRoot);try directory(i.support);try directory(i.destination);try directory(i.data)
        try file(i.binary);try file(i.save)
        guard beneath(i.save,path(i.support,campaignRelative+"/SaveData")),sourceSaves(i.support).contains(i.save) else{try fail("Select a regular non-Ironman campaign save from this profile.")}
        let libraries=Array(Set(steamLibraries()+[i.library]))
        let workshops=libraries.map{path($0,"steamapps/workshop/content/268500")}
        let protected=[i.gameRoot,i.support,defaultSupport(),path(steamHome(),"userdata")]+workshops+[path(fm.homeDirectoryForCurrentUser,"Library/Preferences/com.feralinteractive.xcom2.plist"),path(fm.homeDirectoryForCurrentUser,"Library/Preferences/com.feralinteractive.xcom2")]
        guard !([steamHome()]+libraries.map{path($0,"steamapps")}+protected).contains(where:{beneath(i.destination,$0)}) else{try fail("Choose a benchmark destination outside the original game and Steam data.")}
        let inventory=try ModInventory.read(game:i.game,support:i.support)
        guard inventory.missing(mods.ids).isEmpty else{try fail("Selected mod preset includes missing or ambiguous installed mods.")}
        try checkSpace(i.destination)
        progress("Verifying the installed executable and selected save…")
        let original=try Data(contentsOf:i.binary)
        let patched=try patchExecutable(original)
        let saveHash=try hashFile(i.save)
        let sourceApp=try tree(i.game,allowedLinks:[i.gameRoot])
        let sourceHome=try tree(i.support,allowedLinks:workshops+[i.gameRoot])
        try cancel.check()
        let size=sourceApp.values.reduce(UInt64(0)){$0+$1.bytes}+sourceHome.values.reduce(UInt64(0)){$0+$1.bytes}
        try checkSpace(i.destination,estimated:size*2)
        let root=path(i.destination,"XCOM2Benchmark-"+UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let canary=path(root,"isolation-canary")
        try Data("private benchmark canary".utf8).write(to:canary,options:.withoutOverwriting)
        try Data("XCOM2Benchmark portable beta\n".utf8).write(to:path(root,"owner"),options:.withoutOverwriting)
        allocated(root)
        var trials=[String:Trial]()
        for name in [GameProfile.stock.rawValue,compare.rawValue] {
            try cancel.check()
            progress("Preparing "+name+" private copy. This may take several minutes…")
            let dir=path(root,name);try fm.createDirectory(at:dir,withIntermediateDirectories:false)
            let home=path(dir,"Home"),tmp=path(dir,"Tmp")
            try fm.createDirectory(at:path(home,"Library/Application Support/Feral Interactive"),withIntermediateDirectories:true)
            try fm.createDirectory(at:tmp,withIntermediateDirectories:false)
            let app=path(dir,"XCOM 2 WotC.app"),support=path(home,gameSupportRelative)
            try wait("/bin/cp",["-cRP",i.game.path,app.path])
            try cancel.check()
            try wait("/bin/cp",["-cRP",i.support.path,support.path])
            try cancel.check()
            try fm.createSymbolicLink(at:path(dir,"XCOM2Data"),withDestinationURL:i.data)
            if name != GameProfile.stock.rawValue {
                let exe=path(app,binaryRelative)
                let mode=try fm.attributesOfItem(atPath:exe.path)[.posixPermissions]
                try fm.removeItem(at:exe) // new copied executable only
                try patched.write(to:exe,options:.withoutOverwriting)
                if let mode{try fm.setAttributes([.posixPermissions:mode],ofItemAtPath:exe.path)}
            }
            var expectedApp=sourceApp
            if name != GameProfile.stock.rawValue,let item=sourceApp[binaryRelative]{
                expectedApp[binaryRelative]=Record(kind:item.kind,content:verifiedPatched,bytes:item.bytes,mode:item.mode)
            }
            let gotApp=try tree(app,allowedLinks:[dir,i.gameRoot])
            let gotHome=try tree(support,allowedLinks:workshops+[i.gameRoot])
            guard gotApp==expectedApp,gotHome==sourceHome else{try fail("The copied game or configuration differs from the common snapshot. No benchmark launched.")}
            try applyPrivateMods(mods,home:home)
            try applyPrivateStartupOption(home:home,skip:skipIntro)
            let relocatedSave=path(support,campaignRelative+"/SaveData/"+i.save.lastPathComponent)
            guard try hashFile(relocatedSave)==saveHash else{try fail("The selected save changed during preparation.")}
            let policy=path(dir,"sandbox.sb")
            let other=path(root,name==GameProfile.stock.rawValue ? compare.rawValue:GameProfile.stock.rawValue)
            let deny=protected+[other,canary,path(root,"owner"),policy]
            try sandboxPolicy(deny:deny,canary:canary).write(to:policy,atomically:false,encoding:.utf8)
            let logs=path(support,campaignRelative+"/Logs/Launch.log")
            if name==GameProfile.metal.rawValue {try applyMetalInCopy(support)}
            let verifiedHome=try tree(support,allowedLinks:workshops+[i.gameRoot])
            let combined=Dictionary(uniqueKeysWithValues:gotApp.map{("app/"+$0.key,$0.value)}+verifiedHome.map{("home/"+$0.key,$0.value)})
            trials[name]=Trial(name:name,directory:dir,app:app,home:home,tmp:tmp,policy:policy,policyHash:try hashFile(policy),logs:logs,executableHash:name==GameProfile.stock.rawValue ? verifiedOriginal:verifiedPatched,manifest:combined)
        }
        try cancel.check()
        guard try hashFile(i.binary)==verifiedOriginal else{try fail("Original executable changed during staging.")}
        return Session(directory:root,inputs:i,trials:trials,canary:canary,mods:mods.ids.count,modDigest:mods.digest,skipIntro:skipIntro,saveHash:saveHash)
    }
    static func launch(_ s:Session,_ name:String,cancel:CancellationFlag)throws->RunningTrial {
        try cancel.check();let lease=try GameLease();try ensureGameClosed()
        guard let trial=s.trials[name] else{try fail("Unknown benchmark profile.")}
        let marker=path(trial.directory,"started")
        guard !fm.fileExists(atPath:marker.path),try hashFile(s.inputs.binary)==verifiedOriginal,try hashFile(path(trial.app,binaryRelative))==trial.executableHash else{try fail("Profile has already been used or failed its integrity check.")}
        let save=path(trial.home,gameSupportRelative+"/"+campaignRelative+"/SaveData/"+s.inputs.save.lastPathComponent)
        guard try hashFile(save)==s.saveHash else{try fail("Copied benchmark save changed.")}
        let support=path(trial.home,gameSupportRelative)
        let modSelection=ModSelection(ids:try ModConfig(Data(contentsOf:path(support,modConfigRelative))).ids)
        guard modSelection.digest==s.modDigest else{try fail("The immutable benchmark mod preset changed before launch.")}
        let libraries=Array(Set(steamLibraries()+[s.inputs.library]))
        let homeTree=try tree(support,allowedLinks:libraries.map{path($0,"steamapps/workshop/content/268500")}+[s.inputs.gameRoot])
        let appTree=try tree(trial.app,allowedLinks:[trial.directory,s.inputs.gameRoot])
        let combined=Dictionary(uniqueKeysWithValues:appTree.map{("app/"+$0.key,$0.value)}+homeTree.map{("home/"+$0.key,$0.value)})
        guard combined==trial.manifest else{try fail("Copied settings or files changed before launch. Start a new benchmark.")}
        try file(trial.policy)
        guard try hashFile(trial.policy)==trial.policyHash else{try fail("Isolation policy changed after preparation. Refusing to launch.")}
        var env=ProcessInfo.processInfo.environment.filter{!$0.key.hasPrefix("DYLD_") && !$0.key.hasPrefix("MTL_")}
        env["HOME"]=trial.home.path;env["CFFIXED_USER_HOME"]=trial.home.path;env["TMPDIR"]=trial.tmp.path+"/"
        guard let helper=Bundle.main.executableURL else{try fail("Launcher helper unavailable.")}
        try wait("/usr/bin/sandbox-exec",["-f",trial.policy.path,helper.path,"--probe",trial.home.path,trial.tmp.path,s.canary.path],env:env)
        try cancel.check();try ensureGameClosed()
        if fm.fileExists(atPath:trial.logs.path) {
            try file(trial.logs)
            try fm.moveItem(at:trial.logs,to:path(trial.directory,"previous-launch.log"))
        }
        try Data("started".utf8).write(to:marker,options:.withoutOverwriting)
        let gameLog=path(trial.directory,"game.log")
        try Data().write(to:gameLog,options:.withoutOverwriting)
        let output=try FileHandle(forWritingTo:gameLog)
        try cancel.check()
        var command=[path(trial.app,binaryRelative).path]
        if name==GameProfile.metal.rawValue {
            let accelerator=try MetalAccelerator.require()
            let metalLogs=path(trial.directory,"MetalLogs")
            try fm.createDirectory(at:metalLogs,withIntermediateDirectories:false)
            command=try accelerator.command(executable:path(trial.app,binaryRelative),logDirectory:metalLogs)
        }
        command += startupArguments(s.skipIntro)
        let p=try process("/usr/bin/sandbox-exec",["-f",trial.policy.path]+command,env:env,working:trial.directory,output:output)
        try output.close()
        return RunningTrial(process:p,lease:lease)
    }
    static func cleanupOwned(_ root:URL,destination:URL)throws {
        let lease=try GameLease();defer{withExtendedLifetime(lease){}}
        try ensureGameClosed()
        try directory(root)
        let prefix="XCOM2Benchmark-"
        guard canonicalPath(root.deletingLastPathComponent())==canonicalPath(destination),
              root.lastPathComponent.hasPrefix(prefix),
              UUID(uuidString:String(root.lastPathComponent.dropFirst(prefix.count))) != nil else{try fail("Cannot establish ownership of these files.")}
        let owner=path(root,"owner");try file(owner)
        guard try String(contentsOf:owner,encoding:.utf8)=="XCOM2Benchmark portable beta\n" else{try fail("Cannot establish ownership of these files.")}
        // Only the new, application-owned UUID directory. Symlinks are not traversed by removeItem.
        try fm.removeItem(at:root)
    }
}
struct Markers {
    var map:Double?
    var movie:Double?
}
func parseMarkers(_ text:String)->Markers {
    func values(_ pattern:String)->[Double] {
        let regex=try! NSRegularExpression(pattern:pattern,options:[.anchorsMatchLines])
        return regex.matches(in:text,range:NSRange(text.startIndex...,in:text)).compactMap {m in
            guard let r=Range(m.range(at:1),in:text) else{return nil};return Double(text[r])
        }
    }
    let m=values(#"^\[\s*\d+\.\d+\]\s+XCom_Maps:\s*,\s*[^,]+,\s*,\s*(\d+(?:\.\d+)?)\s*$"#)
    let v=values(#"LOADING MOVIE TIME:\s*(\d+(?:\.\d+)?)\s*sec"#)
    return Markers(map:m.count==1 ? m[0]:nil,movie:v.count==1 ? v[0]:nil)
}
