// Original procedural artwork for Orbit Atelier. No imported art or fonts.
// Run: swift -module-cache-path /tmp/orbit-asset-module-cache tools/generate_assets.swift [project-root]
import AppKit
import CoreGraphics
import Foundation

let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath
let midnight = NSColor(srgbRed: 8/255, green: 21/255, blue: 33/255, alpha: 1)
let mint = NSColor(srgbRed: 157/255, green: 228/255, blue: 207/255, alpha: 1)
let bone = NSColor(srgbRed: 238/255, green: 231/255, blue: 207/255, alpha: 1)
let coral = NSColor(srgbRed: 237/255, green: 143/255, blue: 118/255, alpha: 1)
func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x:x,y:y) }
func circle(_ ctx: CGContext, _ x:Double, _ y:Double, _ r:Double, _ color:NSColor) {
    ctx.setFillColor(color.cgColor); ctx.fillEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
}
func ring(_ ctx: CGContext, center:CGPoint, rx:Double, ry:Double, rotation:Double, start:Double, end:Double, color:NSColor, width:Double) {
    ctx.saveGState(); ctx.translateBy(x:center.x,y:center.y); ctx.rotate(by:rotation)
    let path=CGMutablePath()
    for i in 0...240 { let t=start+(end-start)*Double(i)/240; let p=point(cos(t)*rx,sin(t)*ry); if i==0 {path.move(to:p)} else {path.addLine(to:p)} }
    ctx.addPath(path);ctx.setStrokeColor(color.cgColor);ctx.setLineWidth(width);ctx.setLineCap(.round);ctx.strokePath();ctx.restoreGState()
}
func sparkle(_ ctx:CGContext, x:Double,y:Double,r:Double,color:NSColor) {
    let p=CGMutablePath();p.move(to:point(x,y+r));p.addQuadCurve(to:point(x+r,y),control:point(x+r*0.1,y+r*0.1));p.addQuadCurve(to:point(x,y-r),control:point(x+r*0.1,y-r*0.1));p.addQuadCurve(to:point(x-r,y),control:point(x-r*0.1,y-r*0.1));p.addQuadCurve(to:point(x,y+r),control:point(x-r*0.1,y+r*0.1));p.closeSubpath();ctx.addPath(p);ctx.setFillColor(color.cgColor);ctx.fillPath()
}
func scene(_ ctx: CGContext) {
    ctx.setFillColor(midnight.cgColor);ctx.fill(CGRect(x:0,y:0,width:1024,height:1024))
    let cs=CGColorSpaceCreateDeviceRGB()
    let gradient=CGGradient(colorsSpace:cs,colors:[NSColor(srgbRed:0.10,green:0.23,blue:0.27,alpha:1).cgColor,midnight.cgColor] as CFArray,locations:[0,1])!
    ctx.drawRadialGradient(gradient,startCenter:point(340,770),startRadius:0,endCenter:point(520,520),endRadius:780,options:.drawsAfterEndLocation)
    // Sparse fixed stars: the icon remains legible at home-screen size.
    for (x,y,r) in [(165.0,760.0,2.5),(222,304,2),(824,332,3),(708,862,2.5),(153,540,2),(839,708,2.5),(373,860,2),(754,149,2)] {circle(ctx,x,y,r,bone.withAlphaComponent(0.55))}
    // Rear orbital rings, occluded by the planet.
    ring(ctx,center:point(510,486),rx:359,ry:122,rotation:0.58,start:0,end:Double.pi*2,color:mint.withAlphaComponent(0.2),width:3)
    ring(ctx,center:point(510,486),rx:299,ry:94,rotation:0.58,start:0,end:Double.pi,color:mint.withAlphaComponent(0.58),width:7)
    // An original craterless graphic planet with a thin crescent.
    circle(ctx,510,486,209,NSColor(srgbRed:0.055,green:0.14,blue:0.18,alpha:1))
    ctx.saveGState();ctx.addEllipse(in:CGRect(x:301,y:277,width:418,height:418));ctx.clip()
    let planet=CGGradient(colorsSpace:cs,colors:[NSColor(srgbRed:0.17,green:0.36,blue:0.37,alpha:1).cgColor,NSColor(srgbRed:0.045,green:0.105,blue:0.15,alpha:1).cgColor] as CFArray,locations:[0,1])!
    ctx.drawLinearGradient(planet,start:point(330,650),end:point(650,350),options:[])
    ctx.restoreGState()
    ring(ctx,center:point(510,486),rx:207,ry:207,rotation:0,start:0.8,end:2.6,color:mint.withAlphaComponent(0.55),width:3)
    ring(ctx,center:point(510,486),rx:299,ry:94,rotation:0.58,start:Double.pi,end:Double.pi*2,color:mint,width:7)
    // A warm craft climbing from the lower-left around the planet.
    let flight=CGMutablePath(); flight.move(to:point(199,226));flight.addCurve(to:point(764,761),control1:point(885,121),control2:point(979,588))
    ctx.addPath(flight);ctx.setStrokeColor(bone.withAlphaComponent(0.62).cgColor);ctx.setLineWidth(4);ctx.setLineDash(phase:0,lengths:[1,18]);ctx.setLineCap(.round);ctx.strokePath();ctx.setLineDash(phase:0,lengths:[])
    sparkle(ctx,x:881,y:500,r:17,color:coral)
    sparkle(ctx,x:350,y:204,r:13,color:bone)
    sparkle(ctx,x:844,y:644,r:14,color:bone)
    ctx.saveGState();ctx.translateBy(x:763,y:766);ctx.rotate(by:0.46)
    let hull=CGMutablePath();hull.move(to:point(0,62));hull.addLine(to:point(32,-37));hull.addQuadCurve(to:point(0,-18),control:point(12,-31));hull.addQuadCurve(to:point(-32,-37),control:point(-12,-31));hull.closeSubpath()
    ctx.addPath(hull);ctx.setFillColor(bone.cgColor);ctx.fillPath()
    let flame=CGMutablePath();flame.move(to:point(-10,-34));flame.addLine(to:point(0,-72));flame.addLine(to:point(10,-34));flame.closeSubpath();ctx.addPath(flame);ctx.setFillColor(coral.cgColor);ctx.fillPath()
    circle(ctx,0,13,7,midnight);ctx.restoreGState()
}
func writePNG(width:Int,height:Int,path:String,draw:(CGContext)->Void) throws {
    let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
    ctx.setAllowsAntialiasing(true);ctx.setShouldAntialias(true)
    draw(ctx);NSGraphicsContext.restoreGraphicsState()
    let bitmap=NSBitmapImageRep(cgImage:ctx.makeImage()!)
    let data=bitmap.representation(using:.png,properties:[:])!;try data.write(to:URL(fileURLWithPath:path))
}
try writePNG(width:1024,height:1024,path:root+"/Assets.xcassets/AppIcon.appiconset/AppIcon.png") { scene($0) }
// Artwork only, not an App Store screenshot. Useful for a future support website.
try writePNG(width:2400,height:1200,path:root+"/Store/OrbitArtwork.png") { ctx in
    ctx.setFillColor(midnight.cgColor);ctx.fill(CGRect(x:0,y:0,width:2400,height:1200))
    ctx.saveGState();ctx.translateBy(x:1260,y:80);scene(ctx);ctx.restoreGState()
    let text:NSString="ORBIT\nATELIER"
    text.draw(at:NSPoint(x:170,y:425),withAttributes:[.font:NSFont.systemFont(ofSize:122,weight:.light),.foregroundColor:bone,.kern:16])
    ("A small craft. A graceful arc." as NSString).draw(at:NSPoint(x:180,y:350),withAttributes:[.font:NSFont.systemFont(ofSize:30,weight:.regular),.foregroundColor:mint])
}
print("Generated opaque 1024×1024 app icon and 2400×1200 original artwork.")
