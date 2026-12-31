import Foundation
import AppKit

struct PlayInputs {
    let game:URL
    let support:URL
    let destination:URL
    var gameRoot:URL{game.deletingLastPathComponent()}
    var library:URL{gameRoot.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()}
    var binary:URL{path(game,binaryRelative)}
    var data:URL{path(gameRoot,"XCOM2Data")}
    var canonicalised:PlayInputs{PlayInputs(game:canonicalURL(game),support:canonicalURL(support),destination:canonicalURL(destination))}
    var identity:String{hash(Data((canonicalPath(game)+"\n"+canonicalPath(support)).utf8))}
}
struct PlayProfile {
    let root:URL
    let inputs:PlayInputs
    let home:URL
    let tmp:URL
    let stock:URL
    let optimised:URL
    let canary:URL
    let owner:URL
    var saveDirectory:URL{path(home,gameSupportRelative+"/"+campaignRelative+"/SaveData")}
}
func defaultPlayDestination(_ game:URL?)->URL {
    if let game,let values=try? game.resourceValues(forKeys:[.volumeURLKey]),let volume=values.allValues[.volumeURLKey] as? URL,volume.path != "/",volume.path != "/System/Volumes/Data",fm.isWritableFile(atPath:volume.path) {
        return canonicalURL(volume)
    }
    return canonicalURL(path(fm.homeDirectoryForCurrentUser,"Library/Application Support"))
}
// Private Play copies only the app bundles and support tree. Game data remains a read-only link.
let minimumPlaySpace:UInt64=20*gib
let playReserve:UInt64=10*gib
func playRequiredSpace(estimated:UInt64)throws->UInt64 {
    let (required,overflow)=estimated.addingReportingOverflow(playReserve)
    guard !overflow else{try fail("Play profile size is too large to estimate safely.")}
    return max(minimumPlaySpace,required)
}
func playSpaceAccepted(available:UInt64,boot:UInt64,estimated:UInt64,existing:Bool)throws->Bool {
    if existing{return true} // verified existing profiles do not stage a new copy
    let required=try playRequiredSpace(estimated:estimated)
    return boot>=40*gib && available>=required
}
func playPreferenceKey(_ game:URL,_ support:URL)->String {
    "playLocation."+hash(Data((canonicalPath(game)+"\n"+canonicalPath(support)).utf8))
}
func storedPlayDestination(_ game:URL?,support:URL)->URL {
    if let game,let existing=UserDefaults.standard.string(forKey:playPreferenceKey(game,support)) {
        // Preserve an explicit choice even if the volume is currently disconnected; do not silently create another profile.
        return canonicalURL(URL(fileURLWithPath:existing,isDirectory:true))
    }
    return defaultPlayDestination(game)
}
// Apple Metal Performance HUD is a process-local diagnostic; never change global defaults or launchctl.
func playGameEnvironment(_ base:[String:String],profile:GameProfile,showMetalHUD:Bool)->[String:String] {
    var result=base.filter{!$0.key.hasPrefix("MTL_HUD_")}
    if profile == .metal && showMetalHUD {result["MTL_HUD_ENABLED"]="1"}
    return result
}
enum PlayEngine {
    static func checkSpace(_ destination:URL,estimated:UInt64=0)throws {
        try directory(destination)
        let values=try destination.resourceValues(forKeys:[.volumeIsLocalKey,.volumeLocalizedFormatDescriptionKey,.volumeAvailableCapacityKey,.volumeURLKey])
        guard values.volumeIsLocal==true,values.volumeLocalizedFormatDescription?.lowercased().contains("apfs")==true,let capacity=values.volumeAvailableCapacity,capacity>=0,fm.isWritableFile(atPath:destination.path) else{try fail("Choose a writable local APFS location for the private Play profile.")}
        let boot=(try URL(fileURLWithPath:"/").resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? 0
        guard UInt64(max(0,boot))>=40*gib else{try fail("Creating a Play profile requires 40 GiB free on the internal startup disk. Choose an existing profile instead or free some space.")}
        if let volume=values.volume, ["/","/System/Volumes/Data"].contains(canonicalPath(volume)) {
            let (required,overflow)=estimated.addingReportingOverflow(40*gib)
            guard !overflow,UInt64(max(0,boot))>=required else{try fail("This internal Play location would reduce startup disk reserve below 40 GiB. Choose another location or an existing profile.")}
        }
        let needed=try playRequiredSpace(estimated:estimated)
        guard try playSpaceAccepted(available:UInt64(capacity),boot:UInt64(max(0,boot)),estimated:estimated,existing:false) else{try fail(String(format:"Creating this private Play profile requires %.1f GiB free at the selected location (%.1f GiB available), including reserve. Choose another location or an existing profile.",Double(needed)/Double(gib),Double(capacity)/Double(gib)))}
    }
    static func selectDestination(_ choice:URL,game:URL,support:URL,existingOnly:Bool)throws->URL {
        let chosen=canonicalURL(choice)
        var destination=chosen
        if chosen.lastPathComponent.hasPrefix("Play-"),chosen.deletingLastPathComponent().lastPathComponent=="XCOM 2 Performance Launcher"{destination=chosen.deletingLastPathComponent().deletingLastPathComponent()}
        else if chosen.lastPathComponent=="XCOM 2 Performance Launcher"{destination=chosen.deletingLastPathComponent()}
        let i=try validateInputs(PlayInputs(game:game,support:support,destination:destination)),p=try profile(i)
        if existingOnly || chosen.lastPathComponent.hasPrefix("Play-") || chosen.lastPathComponent=="XCOM 2 Performance Launcher"{
            // Selecting a named profile or a container should only succeed for the matching owned profile.
            if chosen.lastPathComponent.hasPrefix("Play-"),canonicalPath(chosen) != canonicalPath(p.root){try fail("This Play profile belongs to a different installation.")}
            try verifyProfile(p)
        }
        return i.destination
    }

    static func validateInputs(_ raw:PlayInputs)throws->PlayInputs {
        let i=raw.canonicalised
        try directory(i.game);try directory(i.gameRoot);try directory(i.support);try directory(i.destination);try directory(i.data);try file(i.binary)
        guard i.game.pathExtension.lowercased()=="app",canonicalPath(i.data.deletingLastPathComponent())==canonicalPath(i.gameRoot) else{try fail("Choose the installed War of the Chosen app, alongside its game data.")}
        let libraries=Array(Set(steamLibraries()+[i.library]))
        let forbidden=[i.gameRoot,i.support,defaultSupport(),steamHome()]+libraries.map{path($0,"steamapps")}
        guard !forbidden.contains(where:{beneath(i.destination,$0)}) else{try fail("Choose a play-profile folder outside the original game and Steam data.")}
        guard try hashFile(i.binary)==verifiedOriginal else{try fail("Unsupported original game executable. Only the verified Feral WOTC 1.3.2 Steam version is supported.")}
        return i
    }
    static func profile(_ i:PlayInputs)throws->PlayProfile {
        let parent=path(i.destination,"XCOM 2 Performance Launcher")
        let root=path(parent,"Play-"+String(i.identity.prefix(16)))
        return PlayProfile(root:root,inputs:i,home:path(root,"Home"),tmp:path(root,"Tmp"),stock:path(root,"Stock/XCOM 2 WotC.app"),optimised:path(root,"Optimised/XCOM 2 WotC.app"),canary:path(root,"isolation-canary"),owner:path(root,"owner.json"))
    }
    static func allowedLinks(_ i:PlayInputs)->[URL] {
        Array(Set(steamLibraries()+[i.library])).map{path($0,"steamapps/workshop/content/268500")}+[i.gameRoot]
    }
    static func protectedPaths(_ p:PlayProfile)->[URL] {
        let i=p.inputs
        return [i.gameRoot,i.support,defaultSupport(),path(steamHome(),"userdata"),path(fm.homeDirectoryForCurrentUser,"Library/Preferences/com.feralinteractive.xcom2.plist"),path(fm.homeDirectoryForCurrentUser,"Library/Preferences/com.feralinteractive.xcom2"),p.stock,p.optimised,p.owner,p.canary]+allowedLinks(i)
    }
    static func checkOwner(_ p:PlayProfile)throws {
        try directory(p.root);try file(p.owner)
        let raw=try JSONSerialization.jsonObject(with:Data(contentsOf:p.owner)) as? [String:String]
        guard raw==["version":"1","identity":p.inputs.identity,"state":"prepared"] else{try fail("The private profile is incomplete or belongs to a different installation. Existing data is retained.")}
    }
    static func stage(_ raw:PlayInputs,cancel:CancellationFlag,progress:@escaping(String)->Void)throws->PlayProfile {
        let i=try validateInputs(raw)
        let p=try profile(i)
        try cancel.check();try ensureGameClosed()
        if fm.fileExists(atPath:p.root.path) {
            try checkOwner(p)
            return p
        }
        try checkSpace(i.destination)
        progress("Checking your game and existing saves…")
        let original=try Data(contentsOf:i.binary)
        let patched=try patchExecutable(original)
        let appManifest=try tree(i.game,allowedLinks:[i.gameRoot])
        let supportManifest=try tree(i.support,allowedLinks:allowedLinks(i))
        let size=2*appManifest.values.reduce(UInt64(0)){$0+$1.bytes}+supportManifest.values.reduce(UInt64(0)){$0+$1.bytes}
        try checkSpace(i.destination,estimated:size)
        try cancel.check()
        let parent=p.root.deletingLastPathComponent()
        if fm.fileExists(atPath:parent.path){try directory(parent)}else{try fm.createDirectory(at:parent,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])}
        // Build a fresh, owned staging directory and atomically rename only once verified.
        let temp=path(parent,"Staging-"+UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{if fm.fileExists(atPath:temp.path){try? fm.removeItem(at:temp)}}
        let home=path(temp,"Home"),tmp=path(temp,"Tmp"),stock=path(temp,"Stock/XCOM 2 WotC.app"),optimised=path(temp,"Optimised/XCOM 2 WotC.app")
        try fm.createDirectory(at:path(home,"Library/Application Support/Feral Interactive"),withIntermediateDirectories:true)
        try fm.createDirectory(at:tmp,withIntermediateDirectories:false)
        try fm.createDirectory(at:stock.deletingLastPathComponent(),withIntermediateDirectories:false)
        try fm.createDirectory(at:optimised.deletingLastPathComponent(),withIntermediateDirectories:false)
        progress("Creating your private, persistent play profile…")
        try wait("/bin/cp",["-cRP",i.game.path,stock.path]);try cancel.check()
        try wait("/bin/cp",["-cRP",i.game.path,optimised.path]);try cancel.check()
        let support=path(home,gameSupportRelative)
        try wait("/bin/cp",["-cRP",i.support.path,support.path]);try cancel.check()
        for dir in [stock.deletingLastPathComponent(),optimised.deletingLastPathComponent()] {try fm.createSymbolicLink(at:path(dir,"XCOM2Data"),withDestinationURL:i.data)}
        let exe=path(optimised,binaryRelative)
        let mode=try fm.attributesOfItem(atPath:exe.path)[.posixPermissions]
        try fm.removeItem(at:exe);try patched.write(to:exe,options:.withoutOverwriting)
        if let mode{try fm.setAttributes([.posixPermissions:mode],ofItemAtPath:exe.path)}
        let stockManifest=try tree(stock,allowedLinks:[temp,i.gameRoot])
        let patchedManifest=try tree(optimised,allowedLinks:[temp,i.gameRoot])
        let copiedSupport=try tree(support,allowedLinks:allowedLinks(i))
        var expectedPatched=appManifest
        if let item=appManifest[binaryRelative]{expectedPatched[binaryRelative]=Record(kind:item.kind,content:verifiedPatched,bytes:item.bytes,mode:item.mode)}
        guard stockManifest==appManifest,patchedManifest==expectedPatched,copiedSupport==supportManifest else{try fail("Private profile did not match the source. Originals untouched.")}
        guard try hashFile(i.binary)==verifiedOriginal else{try fail("Original game changed while creating the copy.")}
        let remaining=(try i.destination.resourceValues(forKeys:[.volumeAvailableCapacityKey])).volumeAvailableCapacity ?? 0
        let remainingBoot=(try URL(fileURLWithPath:"/").resourceValues(forKeys:[.volumeAvailableCapacityKey])).volumeAvailableCapacity ?? 0
        guard UInt64(max(0,remaining))>=playReserve,UInt64(max(0,remainingBoot))>=40*gib else{try fail("Play staging consumed more available space than expected. The unfinished private copy will be removed; your originals are untouched.")}
        try Data("private play canary".utf8).write(to:path(temp,"isolation-canary"),options:.withoutOverwriting)
        let owner=try JSONSerialization.data(withJSONObject:["version":"1","identity":i.identity,"state":"prepared"],options:[.sortedKeys])
        try owner.write(to:path(temp,"owner.json"),options:.withoutOverwriting)
        try cancel.check()
        try fm.moveItem(at:temp,to:p.root)
        return p
    }
    static func verifyProfile(_ p:PlayProfile)throws {
        try checkOwner(p);try directory(p.home);try directory(p.tmp);try directory(p.stock);try directory(p.optimised)
        try file(p.canary);try file(path(p.stock,binaryRelative));try file(path(p.optimised,binaryRelative))
        guard try hashFile(p.inputs.binary)==verifiedOriginal,try hashFile(path(p.stock,binaryRelative))==verifiedOriginal,try hashFile(path(p.optimised,binaryRelative))==verifiedPatched else{try fail("A game executable changed. Original game unaffected.")}
        for dir in [p.stock.deletingLastPathComponent(),p.optimised.deletingLastPathComponent()] {
            let data=path(dir,"XCOM2Data")
            guard (try data.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink==true,canonicalPath(data)==canonicalPath(p.inputs.data) else{try fail("Game data link changed.")}
        }
        _=try tree(path(p.home,gameSupportRelative),allowedLinks:allowedLinks(p.inputs),hashFiles:false)
    }
    static func isolation(_ p:PlayProfile,verifyOnly:Bool=false,extraProtection:[URL]=[])throws->(URL,[String:String]) {
        try verifyProfile(p)
        let policy=path(p.root,"launch-sandbox-"+UUID().uuidString+".sb")
        // The copied Home and Tmp are writable; both copied executables and all original user/game paths are read-only.
        let protections=protectedPaths(p)+[policy]+extraProtection
        let data=try sandboxPolicy(deny:protections,canary:p.canary)
        try Data(data.utf8).write(to:policy,options:.withoutOverwriting)
        guard try hashFile(policy)==hash(Data(data.utf8)) else{try fail("Isolation policy hash changed.")}
        var env=ProcessInfo.processInfo.environment.filter{!$0.key.hasPrefix("DYLD_") && !$0.key.hasPrefix("MTL_")}
        env["HOME"]=p.home.path;env["CFFIXED_USER_HOME"]=p.home.path;env["TMPDIR"]=p.tmp.path+"/"
        guard let helper=Bundle.main.executableURL else{try fail("Launcher helper unavailable.")}
        try wait("/usr/bin/sandbox-exec",["-f",policy.path,helper.path,"--probe",p.home.path,p.tmp.path,p.canary.path],env:env)
        if verifyOnly{try fm.removeItem(at:policy)}
        return (policy,env)
    }
    static func launch(_ raw:PlayInputs,choice:GameProfile,mods:ModSelection,expectedPrior:ModSelection,skipIntro:Bool,showMetalHUD:Bool,preferGameMode:Bool,display:Int?,cancel:CancellationFlag,progress:@escaping(String)->Void)throws->(PlayProfile,RunningTrial,URL,RendererSession,DisplaySession) {
        let lease=try GameLease()
        let accelerator = choice == .metal ? try MetalAccelerator.require() : nil
        let inventory=try ModInventory.read(game:raw.game,support:raw.support)
        guard inventory.missing(mods.ids).isEmpty else{try fail("Selected mod preset includes missing or ambiguous installed mods. Review Mod Manager.")}
        let p=try stage(raw,cancel:cancel,progress:progress)
        let renderer=RendererSession(marker:path(p.root,"renderer-session.json"),preferences:path(p.home,gameSupportRelative+"/Preferences Data"))
        try renderer.settle()
        let displaySession=DisplaySession(marker:path(p.root,"display-session.json"),home:p.home)
        try displaySession.settle()
        try verifyProfile(p)
        let current=try ModConfig(Data(contentsOf:path(p.home,gameSupportRelative+"/"+modConfigRelative))).ids
        guard current==expectedPrior.ids || current==mods.ids else{try fail("The private mod selection changed before launch. Review your preset and try again.")}
        try applyPrivateMods(mods,home:p.home)
        try applyPrivateStartupOption(home:p.home,skip:skipIntro)
        progress("Verifying game integrity and private-save isolation…")
        let useSession=choice == .metal && preferGameMode && supportsGameModeSession()
        let sessionDir=useSession ? try createSessionDirectory(p):nil
        let (policy,env)=try isolation(p,extraProtection:sessionDir.map(sessionProtections) ?? [])
        try cancel.check();try ensureGameClosed()
        let log=path(p.root,"game-"+UUID().uuidString+".log")
        try Data().write(to:log,options:.withoutOverwriting)
        let handle=try FileHandle(forWritingTo:log)
        let app=choice == .stock ? p.stock:p.optimised
        var command=[path(app,binaryRelative).path]
        var metalDir:URL?
        do {
        try displaySession.enable(display)
        if let accelerator {
            let metalLogs=path(p.root,"Metal-"+UUID().uuidString)
            try fm.createDirectory(at:metalLogs,withIntermediateDirectories:false)
            metalDir=metalLogs
            try renderer.enable()
            command=try accelerator.command(executable:path(app,binaryRelative),logDirectory:metalLogs)
        }
        command += startupArguments(skipIntro)
            try cancel.check()
            if let sessionDir,let metalDir {
                let request=try makeGameSessionRequest(p,directory:sessionDir,policy:policy,log:log,metalLog:metalDir,skipIntro:skipIntro,showHUD:showMetalHUD)
                guard let helper=Bundle.main.executableURL else{try fail("Launcher session monitor unavailable.")}
                // The monitor runs with the launcher’s real home; the LS entry sets private home only before exec.
                let monitorEnv=ProcessInfo.processInfo.environment.filter{!$0.key.hasPrefix("DYLD_") && !$0.key.hasPrefix("MTL_")}
                let monitorLog=path(sessionDir,"monitor.log")
                try Data().write(to:monitorLog,options:.withoutOverwriting)
                let monitorHandle=try FileHandle(forWritingTo:monitorLog)
                let running=try process(helper.path,["--session-monitor",request.path],env:monitorEnv,output:monitorHandle)
                try monitorHandle.close()
                try handle.close()
                return (p,RunningTrial(process:running,lease:lease,gameModeSession:true,sessionDiagnostics:monitorLog),log,renderer,displaySession)
            }
            let gameEnv=playGameEnvironment(env,profile:choice,showMetalHUD:showMetalHUD)
            let process=try process("/usr/bin/sandbox-exec",["-f",policy.path]+command,env:gameEnv,working:app.deletingLastPathComponent(),output:handle)
            try handle.close()
            return (p,RunningTrial(process:process,lease:lease),log,renderer,displaySession)
        } catch {
            try? handle.close();try? renderer.settle();try? displaySession.settle();throw error
        }
    }
}
