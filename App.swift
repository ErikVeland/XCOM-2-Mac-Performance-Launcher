import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Measurement {
    var menu:Double?
    var tactical:Double?
    var map:Double?
    var movie:Double?
    var status:Int32?
    var complete:Bool {status==0 && menu != nil && tactical != nil}
}
@MainActor final class Model:ObservableObject {
    @Published var game:URL?=discoverGame()
    @Published var support:URL=defaultSupport()
    @Published var saves:[URL]=[]
    @Published var save:URL?
    @Published var destination:URL?
    @Published var stage="setup"
    @Published var status="Select your installed game, campaign save and test folder."
    @Published var busy=false
    @Published var reverse=false
    @Published var cancelled=false
    @Published var current=""
    @Published var measurements:[String:Measurement]=[:]
    @Published var previousReports:[String]=[]
    @Published var session:Session?
    @Published var allocatedFolder:URL?
    private var enabledModCount=0
    private var token=CancellationFlag()
    private var launchClock:Double?
    private var tacticalClock:Double?
    var order:[String] {reverse ? ["Optimised","Stock"]:["Stock","Optimised"]}
    var ready:Bool {game != nil && save != nil && destination != nil}
    init(){refreshSaves();applyLocalIcon()}
    func refreshSaves(){
        saves=sourceSaves(support)
        save=saves.count>1 ? saves[1]:saves.first
    }
    func select(_ kind:String){
        let p=NSOpenPanel();p.allowsMultipleSelection=false
        p.canChooseDirectories=kind != "game";p.canChooseFiles=kind=="game"
        if kind=="game" {p.allowedContentTypes=[.applicationBundle];p.message="Choose your installed XCOM 2 WotC.app."}
        else if kind=="support"{p.message="Choose the Feral Interactive XCOM 2 WotC application-support folder."}
        else{p.message="Choose a local APFS volume or folder for private benchmark copies."}
        if p.runModal() == .OK,let u=p.url {
            let value=u.resolvingSymlinksInPath().standardizedFileURL
            if kind=="game"{game=value;applyLocalIcon()}
            else if kind=="support"{support=value;refreshSaves()}
            else {destination=value}
        }
    }
    var localLogo:NSImage? {
        guard let game else{return nil}
        return NSImage(contentsOf:path(game,"Contents/Resources/wotc-splash.bmp"))
    }
    func applyLocalIcon(){
        if let game,let icon=NSImage(contentsOf:path(game,"Contents/Resources/GameIcon.icns")) {NSApp?.applicationIconImage=icon}
    }
    var storageSummary:String {
        guard let destination else{return "Select test folder"}
        do {
            let n=try BenchmarkEngine.storage(destination)
            return String(format:"%.1f GiB free · 150 GiB required",Double(n)/Double(gib))
        } catch{return error.localizedDescription}
    }
    var storageReady:Bool {
        guard let destination,let n=try? BenchmarkEngine.storage(destination) else{return false}
        return n>=minimumScratch
    }
    func prepare(){
        guard !busy,let game,let save,let destination else{return}
        let inputs=Inputs(game:game,support:support,save:save,destination:destination)
        token=CancellationFlag();let flag=token
        busy=true;cancelled=false;allocatedFolder=nil;stage="preparing";status="Verifying your installation…";measurements=[:]
        Task.detached(priority:.userInitiated){ [self] in
            do {
                let result=try BenchmarkEngine.prepare(inputs,cancel:flag,allocated:{ root in
                    Task{@MainActor in self.allocatedFolder=root}
                },progress:{ message in
                    Task{@MainActor in if !self.cancelled{self.status=message}}
                })
                await MainActor.run{
                    self.session=result;self.allocatedFolder=result.directory;self.enabledModCount=result.mods;self.busy=false
                    self.stage=self.cancelled ? "cancelled":"ready"
                    self.status=self.cancelled ? "Cancelled. Private copies retained.":"Both matched profiles are ready."
                }
            } catch {
                await MainActor.run{self.busy=false;self.stage=self.cancelled ? "cancelled":"error";self.status=error.localizedDescription}
            }
        }
    }
    func start(){
        guard !busy,let session,let name=order.first(where:{measurements[$0]?.status == nil}) else{return}
        current=name;measurements[name]=Measurement();busy=true;stage="starting";status="Verifying and starting "+name+"…"
        launchClock=nil;tacticalClock=nil
        token=CancellationFlag();let flag=token
        Task.detached(priority:.userInitiated){[self] in
            do {
                let run=try BenchmarkEngine.launch(session,name,cancel:flag)
                let p=run.process
                let started=ProcessInfo.processInfo.systemUptime
                await MainActor.run{self.launchClock=started;if !self.cancelled{self.stage="menu";self.status="Wait for the main menu to respond."}}
                p.waitUntilExit()
                withExtendedLifetime(run){}
                let status=p.terminationStatus
                let marker:Markers
                if let url=session.trials[name]?.logs,let log=try? String(contentsOf:url,encoding:.utf8) {marker=parseMarkers(log)}
                else{marker=Markers()}
                let originalHash=try hashFile(session.inputs.binary)
                await MainActor.run{
                    self.busy=false
                    self.measurements[name]?.status=status
                    self.measurements[name]?.map=marker.map
                    self.measurements[name]?.movie=marker.movie
                    guard originalHash==verifiedOriginal else{self.stage="error";self.status="Original game changed externally. Do not use this comparison.";return}
                    if self.cancelled{self.stage="cancelled";self.status="Cancelled. Private copies retained."}
                    else if self.measurements[name]?.complete != true{self.stage="error";self.status="Incomplete or failed run. No performance comparison."}
                    else if self.order.allSatisfy({self.measurements[$0]?.complete==true}){self.stage="complete";self.status="Matched benchmark complete."}
                    else{self.stage="ready";self.status="First run complete. Start the other profile."}
                }
            } catch {
                await MainActor.run{self.busy=false;self.stage=self.cancelled ? "cancelled":"error";self.status=error.localizedDescription}
            }
        }
    }
    func menuReady(){guard stage=="menu",let t=launchClock else{return};measurements[current]?.menu=ProcessInfo.processInfo.systemUptime-t;stage="loadStart"}
    func startLoad(){guard stage=="loadStart" else{return};tacticalClock=ProcessInfo.processInfo.systemUptime;stage="tactical"}
    func tacticalReady(){guard stage=="tactical",let t=tacticalClock else{return};measurements[current]?.tactical=ProcessInfo.processInfo.systemUptime-t;stage="quit";status="Timing captured. Quit XCOM normally."}
    func cancel(){token.cancel();cancelled=true;stage=busy ? "cancelPending":"cancelled";status=busy ? "Stopping after the current operation. If XCOM is open, quit normally.":"Cancelled. No original files changed."}
    func cleanup(){
        guard !busy,let root=allocatedFolder,let destination else{return}
        do{try BenchmarkEngine.cleanupOwned(root,destination:destination);self.session=nil;self.allocatedFolder=nil;status="Private test copies removed."}
        catch{status=error.localizedDescription}
    }
    func reset(){
        guard !busy,allocatedFolder==nil else{return}
        if stage=="complete"{previousReports.append(report())}
        reverse.toggle();cancelled=false;measurements=[:];stage="setup";status="Ready for another test, with order reversed."
    }
    func seconds(_ n:Double?)->String{n.map{String(format:"%.1f s",$0)} ?? "—"}
    func compare(_ key:KeyPath<Measurement,Double?>)->String{
        guard measurements["Stock"]?.complete==true,measurements["Optimised"]?.complete==true,
              let b=measurements["Stock"]?[keyPath:key],let o=measurements["Optimised"]?[keyPath:key],
              b>0 else{return "—"}
        let d=b-o
        if abs(d)<0.05{return "No measurable difference"}
        return String(format:"%.1f s %@ (%.1f%%)",abs(d),d>0 ? "faster":"slower",100*abs(d)/b)
    }
    func report()->String{
        var result=["XCOM 2: War of the Chosen — performance launcher","Feral 1.3.2 / supported Steam executable","Run order: "+order.joined(separator:" then "),"Private local benchmark. No campaign name, user path or mod identity exported.","Enabled mods: "+String(enabledModCount),"Identical starting config and shader cache; OS cache warmth uncontrolled.","Timings marked by the player include task-switching and reaction time.",""]
        for name in order {
            if let m=measurements[name]{result += [name,"Main menu: "+seconds(m.menu),"Tactical ready: "+seconds(m.tactical),"Engine map: "+seconds(m.map),"Loading movie: "+seconds(m.movie),""]}
        }
        result += ["Main menu: "+compare(\.menu),"Tactical: "+compare(\.tactical),"Samples: "+String(measurements.values.filter(\.complete).count)+" completed runs (one per profile).","FPS unavailable: no matched presentation telemetry.","Repeat in reverse order and compare consistency before claiming performance gains."]
        return result.joined(separator:"\n")
    }
    func export(){
        let panel=NSSavePanel();panel.allowedContentTypes=[.plainText];panel.nameFieldStringValue="XCOM2-Benchmark.txt"
        if panel.runModal() == .OK,let u=panel.url{
            do{try (previousReports+[report()]).joined(separator:"\n\n--- Repeat ---\n\n").write(to:u,atomically:true,encoding:.utf8)}
            catch{status=error.localizedDescription}
        }
    }
}
struct BenchmarkTable:View {
    @ObservedObject var model:Model
    var body:some View {
        Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:9) {
            GridRow {Text("MEASUREMENT").font(.caption.weight(.semibold));Text("STOCK").font(.caption.weight(.semibold));Text("OPTIMISED").font(.caption.weight(.semibold));Text("DIFFERENCE").font(.caption.weight(.semibold))}
            Divider()
            GridRow {Text("Main menu");Text(model.seconds(model.measurements["Stock"]?.menu));Text(model.seconds(model.measurements["Optimised"]?.menu));Text(model.compare(\.menu))}
            GridRow {Text("Tactical ready");Text(model.seconds(model.measurements["Stock"]?.tactical));Text(model.seconds(model.measurements["Optimised"]?.tactical));Text(model.compare(\.tactical))}
            GridRow {Text("Engine map");Text(model.seconds(model.measurements["Stock"]?.map));Text(model.seconds(model.measurements["Optimised"]?.map));Text(model.compare(\.map))}
            GridRow {Text("Loading movie");Text(model.seconds(model.measurements["Stock"]?.movie));Text(model.seconds(model.measurements["Optimised"]?.movie));Text(model.compare(\.movie))}
        }.font(.system(.subheadline,design:.monospaced))
    }
}
struct MainView:View {
    @StateObject var m=Model()
    @State private var preview=false
    @State private var confirmCleanup=false
    var body:some View {
        VStack(alignment:.leading,spacing:20){
            ZStack {
                RoundedRectangle(cornerRadius:13).fill(LinearGradient(colors:[Color(red:0.06,green:0.12,blue:0.17),Color(red:0.01,green:0.03,blue:0.04)],startPoint:.topLeading,endPoint:.bottomTrailing))
                HStack(spacing:16) {
                    VStack(alignment:.leading,spacing:5){
                        Text("XCOM 2").font(.system(size:33,weight:.bold,design:.monospaced)).foregroundStyle(.white)
                        Text("WAR OF THE CHOSEN").font(.system(.caption,design:.monospaced).weight(.semibold)).foregroundStyle(.cyan)
                        Text("MAC PERFORMANCE LAUNCHER").font(.system(size:14,weight:.semibold,design:.monospaced)).foregroundStyle(.white)
                        Text("Independent benchmark tool · beta").font(.caption).foregroundStyle(.white.opacity(0.8))
                    }.padding(.leading,20)
                    Spacer(minLength:0)
                    if let art=m.localLogo {
                        Image(nsImage:art).resizable().scaledToFit().frame(width:260,height:150).accessibilityLabel("Original War of the Chosen title artwork, loaded from the installed game")
                    }
                }
            }.frame(height:150).clipShape(RoundedRectangle(cornerRadius:13))
            HStack {
                if m.busy{ProgressView().controlSize(.small)}
                Text(m.status).font(.subheadline.weight(.medium)).fixedSize(horizontal:false,vertical:true)
            }.accessibilityElement(children:.combine)
            switch m.stage {
            case "setup":
                VStack(alignment:.leading,spacing:12) {
                    row("Game",m.game?.lastPathComponent ?? "Not found"){m.select("game")}
                    row("Save folder",m.saves.isEmpty ? "No compatible non-Ironman saves found":"\(m.saves.count) local campaign saves"){m.select("support")}
                    Picker("Benchmark save",selection:$m.save){
                        Text("Select a save").tag(URL?.none)
                        ForEach(m.saves,id:\.self){Text($0.lastPathComponent).tag(Optional($0))}
                    }.disabled(m.saves.isEmpty)
                    row("Test folder",m.destination?.lastPathComponent ?? "Choose a local APFS volume"){m.select("destination")}
                    Text(m.storageSummary).font(.caption).foregroundStyle(.secondary)
                    Toggle("Reverse run order",isOn:$m.reverse)
                    HStack{
                        Button("Prepare benchmark"){m.prepare()}.buttonStyle(.borderedProminent)
                            .disabled(!m.ready || !m.storageReady)
                        Button(preview ? "Hide preview":"Preview results"){preview.toggle()}
                    }
                    if preview{BenchmarkTable(model:m)}
                    Text("Your existing game is used locally. Steam ownership and installation are required. The benchmark compares the stock Feral executable with its hash-verified resource-loading patch. Original saves, mods and game files are not altered.").font(.caption).foregroundStyle(.secondary)
                }
            case "preparing","starting":
                Text("Preparing and verifying private copies. No background process is terminated.")
            case "ready":
                Text("Selected save").font(.headline)
                Text(m.save?.lastPathComponent ?? "").font(.subheadline.monospaced()).textSelection(.enabled)
                Text("Load this same save in both runs. Quit normally without saving.").foregroundStyle(.secondary)
                Button("Start "+(m.order.first(where:{m.measurements[$0]?.status==nil}) ?? "Optimised")){m.start()}.buttonStyle(.borderedProminent).disabled(m.busy)
            case "menu":
                Text("1. Wait until the main menu is responsive. Switch back here immediately.")
                Button("Menu ready"){m.menuReady()}.buttonStyle(.borderedProminent)
            case "loadStart":
                Text("2. Highlight the selected save in Load Game without loading it. Switch here, start timing, then immediately return to the game and load.")
                Button("Start tactical timing"){m.startLoad()}.buttonStyle(.borderedProminent)
            case "tactical":
                Text("3. When you can control your soldiers, return here immediately.")
                Button("Tactical view ready"){m.tacticalReady()}.buttonStyle(.borderedProminent)
            case "quit":
                Text("4. Quit XCOM normally. The engine log will be checked for actual map and movie timings.")
            case "complete":
                BenchmarkTable(model:m)
                Text("Two completed runs, one per profile. Player-confirmed times include reaction and app-switching overhead. Engine markers are components, not total time. FPS is unavailable for a matched test. Same starting shader cache; OS cache warmth uncontrolled.").font(.caption).foregroundStyle(.secondary)
                Button("Save report…"){m.export()}
            case "cancelPending","cancelled":
                Text("Quit XCOM normally. Private copies are retained until you choose to remove them.")
            default:
                Text("No result is calculated for an incomplete or failed benchmark.")
            }
            if ["menu","loadStart","tactical"].contains(m.stage){
                Text("Manual timing includes switching and reaction time. Genuine engine timings will be shown separately when available.").font(.caption).foregroundStyle(.secondary)
            }
            HStack{
                if m.allocatedFolder != nil && !m.busy && ["complete","cancelled","error"].contains(m.stage){
                    Button("Remove test copies…"){confirmCleanup=true}
                }
                if m.allocatedFolder==nil && !m.busy && ["complete","cancelled","error"].contains(m.stage){
                    Button("New benchmark"){m.reset()}
                }
                Spacer()
                if !["setup","complete","cancelled","error"].contains(m.stage){Button("Cancel benchmark"){m.cancel()}}
            }
        }.padding(24).frame(minWidth:690,minHeight:440).confirmationDialog("Remove only this benchmark's private test copies?",isPresented:$confirmCleanup,titleVisibility:.visible){
            Button("Remove test copies",role:.destructive){m.cleanup()}
            Button("Cancel",role:.cancel){}
        } message:{Text("Your report stays visible. The original Steam installation and saves are not removed.")}
    }
    func row(_ label:String,_ value:String,action:@escaping()->Void)->some View {
        HStack(alignment:.firstTextBaseline){Text(label).font(.subheadline.weight(.semibold)).frame(width:115,alignment:.leading);Text(value).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary);Spacer();Button("Choose…",action:action).accessibilityLabel("Choose "+label)}
    }
}
struct GUI:App {
    var body:some Scene{WindowGroup("XCOM 2 Mac Performance Launcher"){MainView()}.windowResizability(.contentSize)}
}
@main struct Entry {
    static func main(){
        let args=CommandLine.arguments
        do{
            if args.count==5,args[1]=="--probe" {
                try canaryProbe(home:URL(fileURLWithPath:args[2]),tmp:URL(fileURLWithPath:args[3]),canary:URL(fileURLWithPath:args[4]));return
            }
            if args.count==3,args[1]=="--verify-local-patch" {
                let u=URL(fileURLWithPath:args[2]);let before=try Data(contentsOf:u);let after=try patchExecutable(before)
                let changed=zip(before,after).filter{$0.0 != $0.1}.count
                guard changed==31 else{try fail("Unexpected changed-byte count.")}
                print("Verified supplied original and patched hashes, 31 changed bytes, no files written.");return
            }
            if args.count==4,args[1]=="--verify-layout" {
                let g=URL(fileURLWithPath:args[2]).resolvingSymlinksInPath()
                let support=URL(fileURLWithPath:args[3]).resolvingSymlinksInPath()
                let root=g.deletingLastPathComponent(),lib=root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                let workshops=Array(Set(steamLibraries()+[lib])).map{path($0,"steamapps/workshop/content/268500")}
                _=try tree(g,allowedLinks:[root],hashFiles:false)
                _=try tree(support,allowedLinks:workshops+[root],hashFiles:false)
                try directory(path(root,"XCOM2Data"))
                guard !sourceSaves(support).isEmpty else{try fail("No local compatible save.")}
                print("Verified detected game data, local profile layout, permitted symlinks and non-Ironman save discovery. No files written.");return
            }
            if args.count==2,args[1]=="--self-test"{try selfTest();return}
        }catch{fputs(error.localizedDescription+"\n",stderr);exit(1)}
        GUI.main()
    }
}
