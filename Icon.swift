import AppKit
import CoreGraphics
let dir=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
let sizes=[16,32,128,256,512]
func draw(_ pixels:Int)throws->Data {
    let image=NSImage(size:NSSize(width:pixels,height:pixels),flipped:false){ rect in
        let w=rect.width/1024
        let c=NSGraphicsContext.current!.cgContext
        c.saveGState();c.scaleBy(x:w,y:w)
        let square=CGRect(x:70,y:70,width:884,height:884)
        let shape=CGPath(roundedRect:square,cornerWidth:204,cornerHeight:204,transform:nil)
        c.addPath(shape);c.clip()
        let gradient=CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:[NSColor(red:0.12,green:0.21,blue:0.26,alpha:1).cgColor,NSColor(red:0.015,green:0.035,blue:0.06,alpha:1).cgColor] as CFArray,locations:[0,1])!
        c.drawLinearGradient(gradient,start:CGPoint(x:110,y:980),end:CGPoint(x:940,y:30),options:[])
        c.addPath(shape);c.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor);c.setLineWidth(9);c.strokePath()
        // Original shield and skull silhouette; never copies a game trademark asset.
        let shield=CGMutablePath()
        shield.move(to:CGPoint(x:512,y:846))
        shield.addQuadCurve(to:CGPoint(x:785,y:760),control:CGPoint(x:638,y:805))
        shield.addLine(to:CGPoint(x:785,y:510))
        shield.addQuadCurve(to:CGPoint(x:512,y:222),control:CGPoint(x:770,y:342))
        shield.addQuadCurve(to:CGPoint(x:239,y:510),control:CGPoint(x:254,y:342))
        shield.addLine(to:CGPoint(x:239,y:760))
        shield.addQuadCurve(to:CGPoint(x:512,y:846),control:CGPoint(x:386,y:805))
        shield.closeSubpath()
        c.addPath(shield);c.setFillColor(NSColor(red:0.035,green:0.10,blue:0.13,alpha:1).cgColor);c.fillPath()
        c.addPath(shield);c.setStrokeColor(NSColor(red:0.28,green:0.84,blue:0.88,alpha:1).cgColor);c.setLineWidth(30);c.setLineJoin(.round);c.strokePath()
        let skull=CGMutablePath()
        skull.move(to:CGPoint(x:512,y:718))
        skull.addCurve(to:CGPoint(x:674,y:557),control1:CGPoint(x:614,y:718),control2:CGPoint(x:674,y:652))
        skull.addQuadCurve(to:CGPoint(x:607,y:473),control:CGPoint(x:670,y:500))
        skull.addLine(to:CGPoint(x:607,y:414))
        skull.addQuadCurve(to:CGPoint(x:573,y:386),control:CGPoint(x:603,y:386))
        skull.addLine(to:CGPoint(x:451,y:386))
        skull.addQuadCurve(to:CGPoint(x:417,y:414),control:CGPoint(x:421,y:386))
        skull.addLine(to:CGPoint(x:417,y:473))
        skull.addQuadCurve(to:CGPoint(x:350,y:557),control:CGPoint(x:354,y:500))
        skull.addCurve(to:CGPoint(x:512,y:718),control1:CGPoint(x:350,y:652),control2:CGPoint(x:410,y:718))
        skull.closeSubpath()
        c.setFillColor(NSColor(red:0.89,green:0.94,blue:0.95,alpha:1).cgColor);c.addPath(skull);c.fillPath()
        c.setFillColor(NSColor(red:0.025,green:0.08,blue:0.10,alpha:1).cgColor)
        c.fillEllipse(in:CGRect(x:394,y:524,width:93,height:78));c.fillEllipse(in:CGRect(x:537,y:524,width:93,height:78))
        let nose=CGMutablePath();nose.move(to:CGPoint(x:512,y:525));nose.addLine(to:CGPoint(x:485,y:467));nose.addLine(to:CGPoint(x:539,y:467));nose.closeSubpath();c.addPath(nose);c.fillPath()
        for x in [468,512,556] {c.fill(CGRect(x:x-7,y:383,width:14,height:43))}
        c.setStrokeColor(NSColor(red:0.96,green:0.77,blue:0.34,alpha:0.9).cgColor);c.setLineWidth(15);c.setLineCap(.round)
        c.move(to:CGPoint(x:381,y:313));c.addLine(to:CGPoint(x:643,y:313));c.strokePath()
        c.restoreGState();return true
    }
    guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:])else{throw NSError(domain:"icon",code:1)}
    return png
}
for s in sizes{
    try draw(s).write(to:dir.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s*2).write(to:dir.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
