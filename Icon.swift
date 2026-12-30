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
        let center=CGPoint(x:512,y:488)
        c.setStrokeColor(NSColor(red:0.08,green:0.78,blue:0.90,alpha:0.28).cgColor);c.setLineWidth(28)
        c.addArc(center:center,radius:266,startAngle:CGFloat.pi*0.8,endAngle:CGFloat.pi*2.2,clockwise:false);c.strokePath()
        c.setStrokeColor(NSColor(red:0.16,green:0.88,blue:0.93,alpha:1).cgColor);c.setLineWidth(35);c.setLineCap(.round)
        c.addArc(center:center,radius:266,startAngle:CGFloat.pi*0.8,endAngle:CGFloat.pi*1.77,clockwise:false);c.strokePath()
        for i in 0...8{
            let angle=CGFloat.pi*0.80 + CGFloat(i)*CGFloat.pi*1.4/8
            let inner:CGFloat=215,outer:CGFloat=244
            c.setStrokeColor(NSColor.white.withAlphaComponent(0.62).cgColor);c.setLineWidth(8)
            c.move(to:CGPoint(x:center.x+cos(angle)*inner,y:center.y+sin(angle)*inner))
            c.addLine(to:CGPoint(x:center.x+cos(angle)*outer,y:center.y+sin(angle)*outer));c.strokePath()
        }
        c.setStrokeColor(NSColor(red:0.94,green:0.77,blue:0.36,alpha:1).cgColor);c.setLineWidth(28)
        c.move(to:center);c.addLine(to:CGPoint(x:684,y:663));c.strokePath()
        c.setFillColor(NSColor(red:0.94,green:0.77,blue:0.36,alpha:1).cgColor)
        c.fillEllipse(in:CGRect(x:478,y:454,width:68,height:68))
        c.setStrokeColor(NSColor(red:0.13,green:0.7,blue:0.8,alpha:0.75).cgColor);c.setLineWidth(13)
        c.move(to:CGPoint(x:223,y:239));c.addLine(to:CGPoint(x:801,y:239));c.strokePath()
        c.restoreGState();return true
    }
    guard let tiff=image.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff),let png=rep.representation(using:.png,properties:[:])else{throw NSError(domain:"icon",code:1)}
    return png
}
for s in sizes{
    try draw(s).write(to:dir.appendingPathComponent("icon_\(s)x\(s).png"))
    try draw(s*2).write(to:dir.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
