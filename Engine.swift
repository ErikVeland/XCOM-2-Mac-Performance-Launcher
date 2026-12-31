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
    var isCancelled:Bool{mutex.lock();defer{mutex.unlock()};return value}
    func check()throws{if isCancelled{try fail("Benchmark cancelled. No game was started.")}}
}
final class GameLease {
    private let fd:Int32
    init() throws {
        let lock=lockPath(mainLeaseName)
        let handle=Darwin.open(lock.path,O_CREAT|O_RDWR|O_NOFOLLOW,mode_t(S_IRUSR|S_IWUSR))
        guard handle>=0 else{try fail("Cannot establish the exclusive launch lock.")}
        guard flock(handle,LOCK_EX|LOCK_NB)==0 else{Darwin.close(handle);try fail("Another launcher test is already starting or running.")}
        do{try ensureNoSession()}catch{flock(handle,LOCK_UN);Darwin.close(handle);throw error}
        fd=handle
    }
    deinit{flock(fd,LOCK_UN);Darwin.close(fd)}
}
struct RunningTrial {
    let process:Process
    let lease:GameLease
    var gameModeSession=false
    var sessionDiagnostics:URL?=nil
    func waitForExit()throws->Int32 {process.waitUntilExit();if gameModeSession{try waitForSessionRelease()};return process.terminationStatus}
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
    var automaticInput:URL?=nil
    var readOnlyDiagnostic=false
    var manualObservation=false
}
func benchmarkSpaceAccepted(available:UInt64,boot:UInt64,estimated:UInt64)->Bool {
    let (required,overflow)=estimated.addingReportingOverflow(10*gib)
    return !overflow && boot>=40*gib && available>=minimumScratch && available>=required
}
// Preserve all non-selected copied saves outside the game's private VFS search
// directory. Never remove or move anything from the original support directory.
func isolateBenchmarkSave(home:URL,trial:URL,sourceName:String,expectedHash:String)throws->URL {
    let folder=path(home,gameSupportRelative+"/"+campaignRelative+"/SaveData"),retained=path(trial,"RetainedBenchmarkSaves")
    guard canonicalPath(home)==canonicalPath(trial)+"/Home",canonicalPath(folder)==canonicalPath(home)+"/"+gameSupportRelative+"/"+campaignRelative+"/SaveData",!fm.fileExists(atPath:retained.path),sourceName.lowercased().hasPrefix("save_"),!sourceName.lowercased().contains("ironman"),sourceName.utf8.count<512,sourceName.utf8.allSatisfy({$0>=32 && $0<128}),!sourceName.contains("/"),!sourceName.contains("\\") else{try fail("Unsupported private single-save benchmark path.")}
    let files=try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isSymbolicLinkKey,.isRegularFileKey])
    let saves=files.filter{$0.lastPathComponent.lowercased().hasPrefix("save_")}
    let selected=path(folder,sourceName);try file(selected);guard try hashFile(selected)==expectedHash,saves.contains(where:{canonicalPath($0)==canonicalPath(selected)}) else{try fail("Selected private save differs from its verified input.")}
    for item in saves{let info=try item.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey]);guard info.isRegularFile==true,info.isSymbolicLink != true,canonicalPath(item)==canonicalPath(folder)+"/"+item.lastPathComponent else{try fail("Unexpected private save file type; original files untouched.")}}
    try fm.createDirectory(at:retained,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    for item in saves where item.lastPathComponent != sourceName {try fm.moveItem(at:item,to:path(retained,item.lastPathComponent))}
    guard try hashFile(selected)==expectedHash,try fm.contentsOfDirectory(atPath:folder.path).filter({$0.lowercased().hasPrefix("save_")})==[sourceName] else{try fail("Private single-save verification failed.")}
    return retained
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
    static func prepare(_ raw:Inputs,compare:GameProfile,mods:ModSelection,skipIntro:Bool,display:Int?,automaticQualification:Bool=false,readOnlyDiagnostic:Bool=false,manualObservation:Bool=false,cancel:CancellationFlag,allocated:@escaping(URL)->Void,progress:@escaping(String)->Void)throws->Session {
        let i=raw.canonicalised()
        guard !(readOnlyDiagnostic && manualObservation),!(readOnlyDiagnostic || manualObservation) || automaticQualification else{try fail("Diagnostics require explicit isolated preparation.")}
        let singleStock=readOnlyDiagnostic || manualObservation
        guard compare != .stock || singleStock else{try fail("Choose an optimised comparison profile.")}
        if compare == .metal && !singleStock{_=try MetalAccelerator.require()}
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
        try checkSpace(i.destination,estimated:size*(singleStock ? 1:2))
        let root=path(i.destination,"XCOM2Benchmark-"+UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let canary=path(root,"isolation-canary")
        try Data("private benchmark canary".utf8).write(to:canary,options:.withoutOverwriting)
        try Data("XCOM2Benchmark portable beta\n".utf8).write(to:path(root,"owner"),options:.withoutOverwriting)
        allocated(root)
        let automaticInput:URL?
        if automaticQualification {
            let input=path(root,"BenchmarkInput.save")
            try fm.copyItem(at:i.save,to:input)
            guard try hashFile(input)==saveHash else{try fail("Automatic qualification input hash mismatch.")}
            automaticInput=input
        } else {automaticInput=nil}
        var trials=[String:Trial]()
        for name in (singleStock ? [GameProfile.stock.rawValue]:[GameProfile.stock.rawValue,compare.rawValue]) {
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
            let driverRetained:URL? = automaticQualification && !readOnlyDiagnostic ? try isolateBenchmarkSave(home:home,trial:dir,sourceName:i.save.lastPathComponent,expectedHash:saveHash):nil
            try applyDisplayInCopy(home:home,index:display)
            let relocatedSave=path(support,campaignRelative+"/SaveData/"+i.save.lastPathComponent)
            guard try hashFile(relocatedSave)==saveHash else{try fail("The selected save changed during preparation.")}
            let policy=path(dir,"sandbox.sb")
            let other=path(root,name==GameProfile.stock.rawValue ? compare.rawValue:GameProfile.stock.rawValue)
            let deny=protected+[other,canary,path(root,"owner"),policy]+(automaticInput.map{[$0]} ?? [])+(driverRetained.map{[$0]} ?? [])
            try sandboxPolicy(deny:deny,canary:canary).write(to:policy,atomically:false,encoding:.utf8)
            let logs=path(support,campaignRelative+"/Logs/Launch.log")
            if name==GameProfile.metal.rawValue {try applyMetalInCopy(support)}
            let verifiedHome=try tree(support,allowedLinks:workshops+[i.gameRoot])
            let combined=Dictionary(uniqueKeysWithValues:gotApp.map{("app/"+$0.key,$0.value)}+verifiedHome.map{("home/"+$0.key,$0.value)})
            trials[name]=Trial(name:name,directory:dir,app:app,home:home,tmp:tmp,policy:policy,policyHash:try hashFile(policy),logs:logs,executableHash:name==GameProfile.stock.rawValue ? verifiedOriginal:verifiedPatched,manifest:combined)
        }
        try cancel.check()
        guard try hashFile(i.binary)==verifiedOriginal else{try fail("Original executable changed during staging.")}
        return Session(directory:root,inputs:i,trials:trials,canary:canary,mods:mods.ids.count,modDigest:mods.digest,skipIntro:skipIntro,saveHash:saveHash,automaticInput:automaticInput,readOnlyDiagnostic:readOnlyDiagnostic,manualObservation:manualObservation)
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
        var env=ProcessInfo.processInfo.environment.filter{!$0.key.hasPrefix("DYLD_") && !$0.key.hasPrefix("MTL_") && !$0.key.hasPrefix("X2B_")}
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
        if let input=s.automaticInput {
            try file(input)
            guard canonicalPath(input)==canonicalPath(s.directory)+"/BenchmarkInput.save",try hashFile(input)==s.saveHash else{try fail("Automatic benchmark input was changed or relocated. No game started.")}
            let preferences=path(trial.home,gameSupportRelative+"/Preferences Data")
            try verifyStandardDiagnosticPreferences(Data(contentsOf:preferences))
            if !s.readOnlyDiagnostic {let folder=save.deletingLastPathComponent();guard try fm.contentsOfDirectory(atPath:folder.path).filter({$0.lowercased().hasPrefix("save_")})==[s.inputs.save.lastPathComponent] else{try fail("Private benchmark lost its single-save identity.")}}
            let telemetry=try BenchmarkTelemetry.require()
            let telemetryDir=path(trial.directory,"Telemetry")
            try fm.createDirectory(at:telemetryDir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            command=try telemetry.command(existing:command,input:input,directory:telemetryDir,original:trial.executableHash==verifiedOriginal,readOnly:s.readOnlyDiagnostic,selectedFilename:s.readOnlyDiagnostic ? nil:s.inputs.save.lastPathComponent,manualObservation:s.manualObservation)
        }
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


// Original WOTC engine AutoTest qualification only. This route is intentionally
// not enabled in the public GUI until actual save-load and exit proof exists.
// Shipped code parses AUTOTEST, AutoTestClass, AutoTestSave and FORCELOGFLUSH.
// X2BenchmarkAutoTestMgr waits for the main menu and passes AutoTestSaveName
// directly to LoadSaveFromFile; LevelLoadStats disconnects after the match.
func autoTestQualificationArguments(input:URL)throws->[String] {
    let p=canonicalPath(input)
    guard p.hasPrefix("/"),p.utf8.count<900,!p.contains("\""),!p.contains("\n"),!p.contains("\r"),!p.contains("\0") else{try fail("Automatic qualification path cannot be represented safely.")}
    // The native UE3 parser accepts the string option, including quoted paths.
    // A space-free path is preferred during qualification to remove ambiguity.
    let value=p.contains(where:{$0.isWhitespace}) ? "\""+p+"\"":p
    return ["-AUTOTEST","-AutoTestClass=XComGame.X2BenchmarkAutoTestMgr_LevelLoadStats","-AutoTestSave="+value,"-FORCELOGFLUSH","-DEFAULTMAP=XComShell?AutoTests=1"]
}
// The Feral wrapper reads Software/MacDoze/Config/ExtraCommandLineEnabled
// and appends ExtraCommandLine to its engine command string. Retail argv
// alone did not activate AutoTest or visibly flush the engine log. The next
// private qualification uses this verified configuration handoff, not argv.
private let autoTestConfigXPath="/registry/key[@name='HKEY_CURRENT_USER']/key[@name='Software']/key[@name='MacDoze']/key[@name='Config']"
func autoTestPreferenceValues(_ bytes:Data)throws->(command:String,enabled:String) {
    let doc=try XMLDocument(data:bytes,options:[.nodeLoadExternalEntitiesNever])
    let configs=try doc.nodes(forXPath:autoTestConfigXPath)
    guard configs.count==1,let config=configs.first as? XMLElement else{try fail("Unsupported private Feral command configuration.")}
    let values=config.elements(forName:"value"),cmds=values.filter{$0.attribute(forName:"name")?.stringValue=="ExtraCommandLine"},flags=values.filter{$0.attribute(forName:"name")?.stringValue=="ExtraCommandLineEnabled"}
    guard cmds.count==1,flags.count==1,cmds[0].attribute(forName:"type")?.stringValue=="string",flags[0].attribute(forName:"type")?.stringValue=="integer",let cmd=cmds[0].stringValue,let enabled=flags[0].stringValue,["0","1"].contains(enabled) else{try fail("Unsupported private Feral command-line preference.")}
    return (cmd,enabled)
}
func verifyStandardDiagnosticPreferences(_ bytes:Data)throws {
    let values=try autoTestPreferenceValues(bytes),lower=values.command.lowercased()
    guard !["autotest","forcelogflush","defaultmap=","-benchmark"].contains(where:{lower.contains($0)}) else{try fail("Standard diagnostic requires ordinary launch preferences without AutoTest, forced flush, default map override, or benchmark mode. No game started.")}
}
func verifyAutoTestQualificationPreferences(_ bytes:Data,input:URL)throws {
    let values=try autoTestPreferenceValues(bytes),args=try autoTestQualificationArguments(input:input)
    guard values.enabled=="1",values.command.hasSuffix(args.joined(separator:" ")) else{try fail("Private Feral AutoTest activation preference was not verified. No game started.")}
}
func autoTestQualificationPreferences(_ bytes:Data,input:URL)throws->Data {
    let values=try autoTestPreferenceValues(bytes)
    let lower=values.command.lowercased()
    guard !["autotest","forceLogFlush".lowercased(),"defaultmap="].contains(where:{lower.contains($0)}),!values.command.contains("&"),!values.command.contains("<"),!values.command.contains(">"),!values.command.contains("\"") else{try fail("Existing private command includes conflicting AutoTest or unsupported quoting.")}
    let args=try autoTestQualificationArguments(input:input)
    let replacement=(values.command.isEmpty ? "":values.command+" ")+args.joined(separator:" ")
    guard !replacement.contains("&"),!replacement.contains("<"),!replacement.contains(">") else{try fail("Unsupported qualification path XML characters.")}
    var result=bytes
    let entries=[("ExtraCommandLine","string",values.command,replacement),("ExtraCommandLineEnabled","integer",values.enabled,"1")]
    for (name,type,old,new) in entries {
        if old==new{continue}
        let prefix="<value name=\""+name+"\" type=\""+type+"\">",suffix="</value>"
        let token=Data((prefix+old+suffix).utf8)
        guard let range=result.range(of:token),result.range(of:token,in:range.upperBound..<result.endIndex)==nil else{try fail("Private Feral command preference could not be changed exactly.")}
        result.replaceSubrange(range,with:Data((prefix+new+suffix).utf8))
    }
    try verifyAutoTestQualificationPreferences(result,input:input)
    return result
}
func applyPrivateAutoTestQualification(home:URL,input:URL)throws {
    let prefs=path(home,gameSupportRelative+"/Preferences Data")
    guard canonicalPath(prefs)==canonicalPath(home)+"/"+gameSupportRelative+"/Preferences Data" else{try fail("Private AutoTest preference resolves outside its expected home.")}
    try file(prefs);let before=try Data(contentsOf:prefs),after=try autoTestQualificationPreferences(before,input:input)
    if before != after {try after.write(to:prefs,options:.atomic)}
}
struct AutomaticLogSnapshot {
    let logOpen:Double?
    let map:String?
    let mapSeconds:Double?
    let mapEvent:Double?
    let loadingMovieSeconds:Double?
    let loadingMovieEvent:Double?
    let cleanClose:Double?
    // No engine marker has yet established visible responsive menu or tactical
    // input-ready state, so those metrics are deliberately omitted here.
    var orderedUniqueLoad:Bool {
        guard let open=logOpen,let mapEvent,let movie=loadingMovieEvent,let mapSeconds,let loadingMovieSeconds else{return false}
        return open<=mapEvent && mapEvent<=movie && mapSeconds>=0 && loadingMovieSeconds>=0 && map != nil
    }
    var cleanlyClosed:Bool {
        guard orderedUniqueLoad,let close=cleanClose,let movie=loadingMovieEvent else{return false}
        return movie<=close
    }
}
func automaticLogSnapshot(_ text:String)->AutomaticLogSnapshot {
    // Live files may end mid-record even with FORCELOGFLUSH. Ignore that record.
    let lines=text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n").dropLast()
    func unique(_ pattern:String)->[[String]] {
        let regex=try! NSRegularExpression(pattern:pattern)
        return lines.compactMap{line in
            guard let m=regex.firstMatch(in:line,range:NSRange(line.startIndex...,in:line)) else{return nil}
            return (1..<m.numberOfRanges).compactMap{index in Range(m.range(at:index),in:line).map{String(line[$0])}}
        }
    }
    let opens=unique(#"^\[\s*(\d+\.\d+)\] Log: Log file open,"#)
    let maps=unique(#"^\[\s*(\d+\.\d+)\] XCom_Maps:\s*,\s*([^,]+?),\s*,\s*(\d+(?:\.\d+)?)\s*$"#)
    let movies=unique(#"^\[\s*(\d+\.\d+)\] Log: --- LOADING MOVIE TIME:\s*(\d+(?:\.\d+)?) sec ---\s*$"#)
    let closes=unique(#"^\[\s*(\d+\.\d+)\] Log: Log file closed,"#)
    let map=maps.count==1 ? maps[0]:[]
    let movie=movies.count==1 ? movies[0]:[]
    return AutomaticLogSnapshot(logOpen:opens.count==1 ? opens[0].first.flatMap(Double.init):nil,
        map:map.count==3 ? map[1]:nil,mapSeconds:map.count==3 ? Double(map[2]):nil,mapEvent:map.first.flatMap(Double.init),
        loadingMovieSeconds:movie.count==2 ? Double(movie[1]):nil,loadingMovieEvent:movie.first.flatMap(Double.init),
        cleanClose:closes.count==1 ? closes[0].first.flatMap(Double.init):nil)
}
struct AutomaticQualificationResult {
    let status:Int32
    let endedNormally:Bool
    let termination:String
    let diagnosticOnly:Bool
    let snapshot:AutomaticLogSnapshot
    let telemetry:BenchmarkTelemetrySnapshot
    let launchToMovieObserved:Double?
    let duration:Double
    // No false pass: original engine file dispatch must be exact, the real Shell
    // UI initialization and tactical finish/HUD markers must bracket the exact load, and the process
    // must exit normally with an explicit engine close record.
    var evidenceComplete:Bool {!diagnosticOnly && endedNormally && status==0 && snapshot.cleanlyClosed && telemetry.qualifiedSequence}
}
extension BenchmarkEngine {
    // A bounded, explicitly requested private test. No user input injection.
    // Terminating only our child on timeout/cancel is not a clean exit, and
    // never yields a qualified automatic benchmark comparison.
    static func qualifyAutomatic(_ s:Session,name:String,cancel:CancellationFlag,timeout:Double=240,progress:(String)->Void)throws->AutomaticQualificationResult {
        guard s.automaticInput != nil,let trial=s.trials[name],timeout>=15,timeout<=600 else{try fail("Invalid private automatic benchmark qualification.")}
        let run=try launch(s,name,cancel:cancel)
        let started=ProcessInfo.processInfo.systemUptime,p=run.process
        if s.manualObservation{progress("Use the original Load menu to open the only copied save. Wait until tactical view, then quit normally. No stopwatch is needed.")}
        var observed:Double?,normal=true,stopReason:String?,requestedQuit=false,reportedShell=false,reportedInput=false,observedStartup:Double?
        let eventsFile=path(trial.directory,"Telemetry/events.tsv")
        func readTelemetry()->BenchmarkTelemetrySnapshot{(try? BenchmarkTelemetrySnapshot.read(eventsFile)) ?? BenchmarkTelemetrySnapshot(events:[],valid:false)}
        func readLog()->AutomaticLogSnapshot {
            guard let size=try? trial.logs.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=8*1024*1024,let text=try? String(contentsOf:trial.logs,encoding:.utf8) else{return automaticLogSnapshot("")}
            return automaticLogSnapshot(text)
        }
        while p.isRunning {
            if cancel.isCancelled || ProcessInfo.processInfo.systemUptime-started>=timeout {
                if s.manualObservation {
                    // An expired or cancelled passive observation is unqualified,
                    // but never signals or kills the game. Await its normal exit.
                    if normal {normal=false;stopReason=cancel.isCancelled ? "Cancelled":"Timed out";progress("Manual observation no longer qualifies. Quit the private game normally.")}
                }else{normal=false;stopReason=cancel.isCancelled ? "Cancelled":"Timed out";p.terminate();break}
            }
            let current=readLog(),telemetry=readTelemetry()
            if s.readOnlyDiagnostic,telemetry.valid,telemetry.count("engine_running_flag")==1,observedStartup==nil {
                observedStartup=ProcessInfo.processInfo.systemUptime
                progress("Original engine startup-complete flag observed. Allowing the normal shell to settle.")
            }
            if s.readOnlyDiagnostic,!requestedQuit,let at=observedStartup,ProcessInfo.processInfo.systemUptime-at>=20 {
                requestedQuit=true
                if let application=NSRunningApplication(processIdentifier:p.processIdentifier),
                   let executable=application.executableURL,canonicalPath(executable)==canonicalPath(path(trial.app,binaryRelative)),
                   let bundle=application.bundleURL,canonicalPath(bundle)==canonicalPath(trial.app),application.terminate() {
                    progress("Normal-launch startup flag confirmed. Requested normal quit of the exact private game.")
                }else{progress("Normal-launch startup flag confirmed; no safe registered quit route. Waiting for bounded diagnostic timeout.")}
            }
            if telemetry.valid,(telemetry.count("shell_ui_initialised")>0 || telemetry.count("driver_shell_ready")>0),!reportedShell{reportedShell=true;progress("Original shell UI readiness boundary observed.")}
            if telemetry.valid,(telemetry.exactDirectDispatch),!reportedInput{reportedInput=true;progress("Engine dispatched the verified isolated save.")}
            if current.orderedUniqueLoad && observed==nil {
                observed=ProcessInfo.processInfo.systemUptime-started
                progress("Original engine reported a tactical map and completed loading movie. Waiting for normal exit.")
            }
            if !s.manualObservation,!requestedQuit,current.orderedUniqueLoad,telemetry.hasTacticalBoundary,telemetry.count("driver_native_tables_verified")==0,telemetry.count("driver_native_tables_verified_v3")==0,telemetry.count("driver_native_tables_verified_v4")==0,telemetry.count("driver_native_tables_verified_v5")==0 {
                requestedQuit=true
                // A standard macOS graceful termination request is allowed only
                // for this exact registered private child. No global input or
                // other process is targeted. A direct unregistered game may
                // not accept this; then the engine must exit normally itself.
                if let application=NSRunningApplication(processIdentifier:p.processIdentifier),
                   let executable=application.executableURL,canonicalPath(executable)==canonicalPath(path(trial.app,binaryRelative)),
                   let bundle=application.bundleURL,canonicalPath(bundle)==canonicalPath(trial.app),application.terminate() {
                    progress("Required engine callbacks observed; requested normal quit of the exact private game.")
                }else{progress("Required engine callbacks observed; awaiting the original engine's normal exit.")}
            }
            Thread.sleep(forTimeInterval:0.75)
        }
        if !normal && !s.manualObservation {
            let deadline=ProcessInfo.processInfo.systemUptime+12
            while p.isRunning && ProcessInfo.processInfo.systemUptime<deadline {Thread.sleep(forTimeInterval:0.25)}
            if p.isRunning {kill(p.processIdentifier,SIGKILL)}
        }
        p.waitUntilExit()
        let final=readLog()
        let telemetry=readTelemetry()
        guard try hashFile(s.inputs.binary)==verifiedOriginal,let input=s.automaticInput,try hashFile(input)==s.saveHash,try hashFile(path(trial.home,gameSupportRelative+"/"+campaignRelative+"/SaveData/"+s.inputs.save.lastPathComponent))==s.saveHash else{try fail("Original game or isolated input changed. Discard qualification.")}
        withExtendedLifetime(run){}
        let duration=ProcessInfo.processInfo.systemUptime-started
        let termination=(stopReason.map{$0+"; "} ?? "")+(p.terminationReason == .exit ? "Exit status ":"Signal ")+String(p.terminationStatus)
        let result=AutomaticQualificationResult(status:p.terminationStatus,endedNormally:normal && p.terminationReason == .exit,termination:termination,diagnosticOnly:s.readOnlyDiagnostic || s.manualObservation,snapshot:final,telemetry:telemetry,launchToMovieObserved:observed,duration:duration)
        let receipt=path(trial.directory,"qualification-receipt.json")
        guard canonicalPath(trial.directory)==canonicalPath(s.directory)+"/"+trial.name,canonicalPath(receipt)==canonicalPath(trial.directory)+"/qualification-receipt.json" else{try fail("Diagnostic receipt path changed.")}
        var payload:[String:Any]=["schema":1,"diagnosticOnly":s.readOnlyDiagnostic || s.manualObservation,"launchRoute":s.manualObservation ? "diagnostic-manual-save-v1":s.readOnlyDiagnostic ? "standard-stock-no-autotest":"standard-direct-save-dispatch-v5","status":p.terminationStatus,"termination":termination,"durationSeconds":duration,"telemetryValid":telemetry.valid,"events":telemetry.events.map{["event":$0.name,"nanoseconds":$0.nanoseconds] as [String:Any]},"engineLogClosed":final.cleanlyClosed,"qualified":result.evidenceComplete]
        if s.manualObservation && result.endedNormally && result.status==0 && final.cleanlyClosed,let seconds=telemetry.manualNativeLoadToHUDSeconds {
            payload["manualNativeLoadToHUDSeconds"]=seconds
        }
        try JSONSerialization.data(withJSONObject:payload,options:[.prettyPrinted,.sortedKeys]).write(to:receipt,options:.withoutOverwriting)
        return result
    }
}


// A separate byte-identical observer for Stock and optimised comparisons.
// It is deliberately not present in the normal Play handoff or manual benchmark.
struct BenchmarkTelemetry {
    let library:URL
    static func require()throws->BenchmarkTelemetry {
        guard let root=Bundle.main.privateFrameworksURL,let seal=Bundle.main.url(forResource:"BenchmarkTelemetry",withExtension:"sha256") else{try fail("Benchmark telemetry is unavailable.")}
        let lib=path(root,"XCOM2BenchmarkTelemetry.dylib")
        try file(lib);try file(seal)
        let expected=try String(contentsOf:seal,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
        guard expected.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,try hashFile(lib)==expected else{try fail("Benchmark telemetry integrity verification failed.")}
        return BenchmarkTelemetry(library:lib)
    }
    func command(existing:[String],input:URL,directory:URL,original:Bool,readOnly:Bool=false,selectedFilename:String?=nil,manualObservation:Bool=false)throws->[String] {
        let lib=canonicalPath(library),save=canonicalPath(input),logs=canonicalPath(directory)
        guard !lib.contains(":"),save.utf8.count<900,logs.utf8.count<900,save.utf8.allSatisfy({$0<128}),!existing.isEmpty else{try fail("Unsupported benchmark telemetry paths.")}
        guard !(readOnly && manualObservation),!(readOnly || manualObservation) || original,!manualObservation || selectedFilename != nil else{try fail("Diagnostics are limited to explicit Stock observations.")}
        if let name=selectedFilename{guard !readOnly,name.lowercased().hasPrefix("save_"),name.utf8.count<512,!name.contains("/"),!name.contains("\\"),name.utf8.allSatisfy({$0>=32 && $0<128}) else{try fail("Invalid private driver save identity.")}}
        let observer=["X2B_MODE="+(manualObservation ? "diagnostic-manual-save-v1":readOnly ? "diagnostic-readonly-v1":selectedFilename != nil ? "direct-save-dispatch-v5":"qualification-v1"),"X2B_INPUT="+save,"X2B_DIR="+logs,"X2B_VARIANT="+(original ? "stock":"patched")]+(selectedFilename.map{["X2B_SELECTED_FILENAME="+$0]} ?? [])
        if existing[0]=="/usr/bin/env" {
            guard existing.count>=3,existing[1].hasPrefix("DYLD_INSERT_LIBRARIES="),!existing.contains(where:{$0.hasPrefix("X2B_")}) else{try fail("Unexpected accelerator handoff.")}
            // Exact same observer loaded first on both profiles.
            let other=String(existing[1].dropFirst("DYLD_INSERT_LIBRARIES=".count))
            return ["/usr/bin/env","DYLD_INSERT_LIBRARIES="+lib+":"+other]+observer+Array(existing.dropFirst(2))
        }
        return ["/usr/bin/env","DYLD_INSERT_LIBRARIES="+lib]+observer+existing
    }
}
struct BenchmarkTelemetryEvent {
    let sequence:UInt64
    let nanoseconds:UInt64
    let name:String
}
struct BenchmarkTelemetrySnapshot {
    let events:[BenchmarkTelemetryEvent]
    let valid:Bool
    private static let allowed:Set<String>=["telemetry_start","native_tables_verified","native_tables_readonly","driver_native_tables_verified","driver_native_tables_verified_v2","driver_native_tables_verified_v3","driver_native_tables_verified_v4","driver_native_tables_verified_v5","driver_screen_event_observed","driver_native_init_observed","driver_process_shell_init_handler","driver_process_shell_focus_handler","driver_process_shell_login_handler","driver_process_shell_music_handler","driver_process_load_list_handler","driver_process_hud_init_handler","driver_other_message_manager","driver_other_red_screen","driver_other_difficulty","driver_other_options","driver_other_quick_launch","driver_class_pointer_unavailable","driver_screen_base_unrecognised","driver_native_focus_observed","driver_native_init_other_screen","driver_native_focus_other_screen","driver_process_other_screen","driver_native_init_shell","driver_native_focus_shell","driver_process_shell","driver_native_init_load","driver_native_focus_load","driver_process_load","driver_native_init_hud","driver_native_focus_hud","driver_process_hud","driver_shell_handler_observed","driver_shell_wait_save_table","driver_shell_save_table_ready","driver_shell_wait_focus","driver_shell_wait_load_button","driver_load_button_property_types_missing","driver_load_button_container_property_missing","driver_load_button_container_missing","driver_load_button_children_property_missing","driver_load_button_children_empty","driver_load_button_children_invalid","driver_load_button_no_menu_subclass","driver_load_button_name_missing","driver_load_button_duplicate","driver_load_button_name_not_found","driver_shell_wait_click_function","driver_shell_observed","driver_load_screen_observed","driver_hud_observed","driver_shell_ready","driver_load_clicked","driver_load_click_return","driver_load_list_ready","driver_load_list_callback_verified","driver_load_list_state_verified","driver_load_list_property_types_missing","driver_load_list_state_unavailable","driver_load_list_wait_single_row","driver_load_list_invalid_row","driver_selected_exact","driver_manager_wait_ready","driver_manager_wait_exact_save","driver_original_load_screen_initialised","driver_manager_exact_roundtrip","driver_manager_version_verified","driver_manager_dlc_verified","driver_private_input_bytes_verified","driver_original_delegate_verified","driver_manager_exact_read_complete","driver_manager_read_return","driver_original_callback_success","driver_refused_version","driver_refused_dlc","driver_refused_callback_abi","driver_refused_load_dispatch","driver_refused_read_completion","driver_load_slot_dispatched","driver_load_slot_return","driver_movie_finished","driver_appkit_quit_scheduled","driver_appkit_quit_verified","driver_tick_after_boundary","driver_wait_movie_receiver","driver_wait_loading_movie","driver_engine_quit_verified","driver_engine_quit_return","driver_quit_requested","driver_refused_click","driver_refused_functions","driver_refused_save_identity","driver_refused_other_load","driver_refused_quit","engine_running_flag","shell_focus_signal","tactical_hud_focus_signal","shell_ui_initialised","tactical_hud_initialised","load_game_native_call","autotest_load_file_call","load_file_native_call","exact_input_dispatched","other_input_dispatched","exact_input_dispatch_return","other_input_dispatch_return","tactical_finish_load_return","strategy_finish_load_return","finish_load_native_return","tactical_play_event","player_turn_event","map_timer_start","map_timer_stop","telemetry_shutdown"]
    private static let manualAllowed:Set<String>=["manual_b18_common_gate_fail","manual_b18_common_gate_pass","manual_base_engine_class_missing","manual_common_invalid_meta","manual_common_missing","manual_common_registered","manual_delegate_unproven","manual_engine_class_mismatch","manual_engine_manager_null","manual_engine_manager_present","manual_engine_missing","manual_engine_present","manual_engine_receiver_match","manual_engine_receiver_mismatch","manual_engine_receiver_unavailable","manual_engine_unreadable","manual_expected_save_absent","manual_expected_save_duplicate","manual_expected_save_unique","manual_idtoname_after","manual_idtoname_before","manual_load_off_game_thread","manual_local_user_out_of_bounds","manual_local_user_valid","manual_manager_class_match","manual_manager_class_mismatch","manual_manager_members_unreadable","manual_manager_property_bounds_invalid","manual_manager_property_missing","manual_manager_property_shape_invalid","manual_manager_unavailable","manual_manager_vtable_match","manual_manager_vtable_mismatch","manual_mgr_init_enter","manual_mgr_init_return","manual_mgr_list_complete_delegates_enter","manual_mgr_list_complete_delegates_return","manual_mgr_list_complete_enter","manual_mgr_list_complete_return","manual_mgr_list_start_delegates_enter","manual_mgr_list_start_delegates_return","manual_mgr_login_begin_enter","manual_mgr_login_begin_return","manual_mgr_login_end_enter","manual_mgr_login_end_return","manual_nametoid_after","manual_nametoid_before","manual_native_load_call","manual_native_load_focus_return","manual_native_load_init_return","manual_native_load_return","manual_native_read_call","manual_native_read_return","manual_native_shell_init_return","manual_native_slot_name_match","manual_native_slot_name_mismatch","manual_native_tables_verified_v1","manual_object_property_class_missing","manual_online_subsystem_class_proven","manual_online_subsystem_class_unproven","manual_online_subsystem_null","manual_online_subsystem_present","manual_original_delegate_exact","manual_original_idtoname_exact","manual_original_load_after","manual_original_load_before","manual_original_load_selected_slot","manual_original_nametoid_absent","manual_original_nametoid_found","manual_original_ui_callback_success","manual_original_ui_callback_unproven","manual_postload_engine_receiver_match","manual_postload_engine_receiver_mismatch","manual_probe_end","manual_probe_off_game_thread","manual_read_filename_exact","manual_read_filename_mismatch","manual_read_identity_exact","manual_read_identity_unproven","manual_read_off_game_thread","manual_read_receiver_match","manual_read_receiver_mismatch","manual_read_savefilename_exact","manual_read_savefilename_mismatch","manual_read_slot_match","manual_read_slot_mismatch","manual_read_user_match","manual_read_user_mismatch","manual_save_array_bounds_invalid","manual_save_array_empty","manual_save_array_header_unreadable","manual_save_array_populated","manual_save_array_storage_unreadable","manual_save_name_invalid","manual_shell_delayed_login_enter","manual_shell_delayed_login_return","manual_slot_proven_after_load","manual_slot_proven_at_load","manual_tactical_hud_init","manual_ui_list_complete_enter","manual_ui_list_complete_return","manual_ui_list_started_enter","manual_ui_list_started_return","manual_ui_load_focus_return","manual_ui_load_init_enter","manual_ui_load_init_return"]
    static func parse(_ text:String)->BenchmarkTelemetrySnapshot {
        guard text.utf8.count<=128*1024,text.hasSuffix("\n") else{return Self(events:[],valid:false)}
        var events=[BenchmarkTelemetryEvent]()
        for line in text.split(separator:"\n",omittingEmptySubsequences:false).dropLast() {
            let f=line.split(separator:"\t",omittingEmptySubsequences:false)
            guard f.count==3,let seq=UInt64(f[0]),let t=UInt64(f[1]),seq==UInt64(events.count),t>=(events.last?.nanoseconds ?? 0),(allowed.contains(String(f[2])) || manualAllowed.contains(String(f[2]))),events.count<1024 else{return Self(events:events,valid:false)}
            events.append(BenchmarkTelemetryEvent(sequence:seq,nanoseconds:t,name:String(f[2])))
        }
        let valid=events.first?.name=="telemetry_start" && ["native_tables_verified","native_tables_readonly","driver_native_tables_verified","driver_native_tables_verified_v2","driver_native_tables_verified_v3","driver_native_tables_verified_v4","driver_native_tables_verified_v5","manual_native_tables_verified_v1"].contains(events.dropFirst().first?.name ?? "") && events.filter{$0.name=="telemetry_start"}.count==1 && events.filter{["native_tables_verified","native_tables_readonly","driver_native_tables_verified","driver_native_tables_verified_v2","driver_native_tables_verified_v3","driver_native_tables_verified_v4","driver_native_tables_verified_v5","manual_native_tables_verified_v1"].contains($0.name)}.count==1
        return Self(events:events,valid:valid)
    }
    static func read(_ fileURL:URL)throws->BenchmarkTelemetrySnapshot {
        try file(fileURL)
        guard let size=try fileURL.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=128*1024 else{try fail("Invalid benchmark telemetry file.")}
        return parse(try String(contentsOf:fileURL,encoding:.utf8))
    }
    func first(_ name:String,after:UInt64=0)->BenchmarkTelemetryEvent?{events.first{$0.name==name && $0.sequence>=after}}
    func count(_ name:String)->Int{events.filter{$0.name==name}.count}
    /// Diagnostic interval only; callers additionally require exact private
    /// input hashes and explicit normal exit with the engine close record.
    /// The interval begins at actual native LoadGame, never shell or user input.
    var manualNativeLoadToHUDSeconds:Double? {
        let required=["manual_native_tables_verified_v1","manual_native_load_call","manual_native_load_return","manual_original_delegate_exact","manual_native_read_call","manual_native_read_return","manual_read_identity_exact","manual_original_ui_callback_success","tactical_finish_load_return","manual_tactical_hud_init","telemetry_shutdown"]
        guard valid,required.allSatisfy({count($0)==1}),
              count("manual_slot_proven_at_load")+count("manual_slot_proven_after_load")>=1,
              !events.contains(where:{["manual_load_off_game_thread","manual_read_off_game_thread","manual_engine_receiver_mismatch","manual_postload_engine_receiver_mismatch","manual_native_slot_name_mismatch","manual_original_ui_callback_unproven"].contains($0.name)}),
              let load=first("manual_native_load_call"),let read=first("manual_native_read_call"),let callback=first("manual_original_ui_callback_success"),let finish=first("tactical_finish_load_return"),let hud=first("manual_tactical_hud_init"),let shutdown=first("telemetry_shutdown"),
              load.sequence<read.sequence,read.sequence<callback.sequence,read.sequence<finish.sequence,read.sequence<hud.sequence,
              shutdown.sequence==events.last?.sequence,shutdown.sequence>hud.sequence else{return nil}
        return Double(hud.nanoseconds-load.nanoseconds)/1_000_000_000
    }
    var exactDirectDispatch:Bool {
        guard valid,count("driver_native_tables_verified_v5")==1,
              !events.contains(where:{$0.name.hasPrefix("driver_refused")}),
              count("engine_running_flag")==1 else{return false}
        let chain=["driver_shell_save_table_ready","driver_shell_ready","driver_load_clicked","driver_load_click_return","driver_manager_exact_roundtrip","driver_manager_version_verified","driver_manager_dlc_verified","driver_private_input_bytes_verified","driver_original_delegate_verified","driver_load_slot_dispatched"]
        guard chain.allSatisfy({count($0)==1}),
              count("driver_original_load_screen_initialised")==1,
              let initScreen=first("driver_original_load_screen_initialised"),let click=first("driver_load_clicked"),
              let mapping=first("driver_manager_exact_roundtrip"),
              click.sequence<initScreen.sequence,initScreen.sequence<mapping.sequence else{return false}
        return zip(chain,chain.dropFirst()).allSatisfy{(first($0.0)?.sequence ?? UInt64.max)<(first($0.1)?.sequence ?? 0)}
    }
    var driverBoundary:Bool {
        guard exactDirectDispatch else{return false}
        let required=["driver_load_slot_return","driver_manager_exact_read_complete","driver_manager_read_return","driver_original_callback_success","tactical_finish_load_return","tactical_hud_initialised"]
        guard required.allSatisfy({count($0)==1}),
            let dispatch=first("driver_load_slot_dispatched"),let read=first("driver_manager_exact_read_complete"),
            let readReturn=first("driver_manager_read_return"),let callback=first("driver_original_callback_success"),
            let returned=first("driver_load_slot_return"),let finish=first("tactical_finish_load_return"),let hud=first("tactical_hud_initialised"),
            dispatch.sequence<returned.sequence,dispatch.sequence<read.sequence,
            read.sequence<readReturn.sequence,read.sequence<callback.sequence,
            read.sequence<finish.sequence,read.sequence<hud.sequence else{return false}
        return true
    }
    // Prior diagnostic observers and the failed AutoTest/menu driver are
    // never eligible to produce or trigger a performance comparison.
    var hasTacticalBoundary:Bool { driverBoundary }
    var qualifiedSequence:Bool {
        guard driverBoundary,count("driver_quit_requested")==1,count("driver_tick_after_boundary")==1,count("driver_movie_finished")==1,count("driver_engine_quit_verified")==1,count("driver_engine_quit_return")==1,
            let returned=first("driver_load_slot_return"),let read=first("driver_manager_read_return"),
            let callback=first("driver_original_callback_success"),let finish=first("tactical_finish_load_return"),
            let hud=first("tactical_hud_initialised"),let tick=first("driver_tick_after_boundary",after:max(returned.sequence,read.sequence,callback.sequence,finish.sequence,hud.sequence)),
            let movie=first("driver_movie_finished",after:tick.sequence),let verified=first("driver_engine_quit_verified",after:movie.sequence),
            let quit=first("driver_quit_requested",after:verified.sequence),let quitReturn=first("driver_engine_quit_return",after:quit.sequence),
            let shutdown=first("telemetry_shutdown",after:quitReturn.sequence),
            count("telemetry_shutdown")==1,shutdown.sequence==events.last?.sequence else{return false}
        return true
    }
    // These are exact observed engine boundaries, not proof of a displayed
    // frame or acceptance of user input; no FPS/GPU data are estimated.
    var engineStartupSeconds:Double?{valid ? first("engine_running_flag").map{Double($0.nanoseconds)/1e9}:nil}
    var shellInitialisedSeconds:Double?{valid ? (first("driver_shell_ready") ?? first("shell_ui_initialised")).map{Double($0.nanoseconds)/1e9}:nil}
    var shellFocusSeconds:Double?{valid ? first("shell_focus_signal").map{Double($0.nanoseconds)/1e9}:nil}
    var diagnosticOtherLoadToFinishSeconds:Double? {
        guard valid,count("driver_refused_other_load")==1,count("tactical_finish_load_return")==1,
              let load=first("driver_refused_other_load"),let finish=first("tactical_finish_load_return",after:load.sequence),finish.sequence>load.sequence else{return nil}
        return Double(finish.nanoseconds-load.nanoseconds)/1e9
    }
    var loadToTacticalUISeconds:Double? {
        guard qualifiedSequence,let load=first("driver_load_slot_dispatched"),let finish=first("tactical_finish_load_return",after:load.sequence),let hud=first("tactical_hud_initialised",after:load.sequence) else{return nil}
        return Double(max(finish.nanoseconds,hud.nanoseconds)-load.nanoseconds)/1e9
    }
}
struct AutomaticPairResult {
    let order:[String]
    let trials:[String:AutomaticQualificationResult]
    var reportText:String {
        func seconds(_ value:Double?)->String{value.map{String(format:"%.2f s",$0)} ?? "Not reported"}
        var lines=["XCOM 2: War of the Chosen automatic benchmark",comparable ? "Matched engine qualification complete." : "No comparative performance result.","Run order: "+order.joined(separator:" then ")]
        for profile in order {
            guard let trial=trials[profile] else {lines.append(profile+": Not run");continue}
            lines += ["",profile+": "+(trial.evidenceComplete ? "Qualified":"Not qualified"),trial.termination,"Engine startup: "+seconds(trial.telemetry.engineStartupSeconds),"Shell Load readiness: "+seconds(trial.telemetry.shellInitialisedSeconds),"Native tactical completion: "+seconds(trial.telemetry.loadToTacticalUISeconds),"Map component: "+seconds(trial.snapshot.mapSeconds),"Loading movie: "+seconds(trial.snapshot.loadingMovieSeconds),"Manual/other load observed: "+(trial.telemetry.count("driver_refused_other_load")>0 ? "Yes":"No"),"Normal exit: "+(trial.endedNormally && trial.status==0 && trial.snapshot.cleanlyClosed ? "Confirmed":"Not confirmed")]
            if let partial=trial.telemetry.diagnosticOtherLoadToFinishSeconds {lines.append("Unverified manual/other load to native finish: "+seconds(partial)+" (diagnostic only; not an exact-save or HUD result).")}
        }
        lines += ["","No FPS measurement. Engine markers are not rendered frames. No campaign name, paths or private mod identities exported."]
        return lines.joined(separator:"\n")
    }
    var comparable:Bool {
        guard order.count==2,let stock=trials[GameProfile.stock.rawValue],let other=trials[order.first(where:{$0 != GameProfile.stock.rawValue}) ?? ""],stock.evidenceComplete,other.evidenceComplete else{return false}
        return stock.snapshot.map==other.snapshot.map
    }
}
extension BenchmarkEngine {
    // Internal qualification only: fully automated execution once the original
    // engine has proven it can dispatch the exact input and quit cleanly.
    // Abort after any incomplete trial, never silently fall back to hand clicks.
    static func qualifyPair(_ s:Session,compare:GameProfile,reverse:Bool,cancel:CancellationFlag,progress:(String)->Void)throws->AutomaticPairResult {
        let order=(s.readOnlyDiagnostic || s.manualObservation) ? [GameProfile.stock.rawValue]:(reverse ? [compare.rawValue,GameProfile.stock.rawValue]:[GameProfile.stock.rawValue,compare.rawValue])
        var results:[String:AutomaticQualificationResult]=[:]
        for name in order {
            try cancel.check()
            progress("Starting "+name+" isolated engine qualification.")
            let run=try qualifyAutomatic(s,name:name,cancel:cancel,progress:progress)
            results[name]=run
            if !run.evidenceComplete{break}
        }
        return AutomaticPairResult(order:order,trials:results)
    }
}
