import Foundation
import CoreGraphics
import ImageIO

let destination = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
func color(_ hex:Int,_ alpha:CGFloat=1) -> CGColor {
    CGColor(srgbRed:CGFloat(hex>>16&255)/255,green:CGFloat(hex>>8&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
}
func shape(_ ctx:CGContext,_ rect:CGRect,_ radius:CGFloat,_ top:Int,_ bottom:Int) {
    let path = CGPath(roundedRect:rect,cornerWidth:radius,cornerHeight:radius,transform:nil)
    ctx.saveGState();ctx.addPath(path);ctx.clip()
    let gradient = CGGradient(colorsSpace:rgb,colors:[color(top),color(bottom)] as CFArray,locations:[0,1])!
    ctx.drawLinearGradient(gradient,start:CGPoint(x:512,y:rect.maxY),end:CGPoint(x:512,y:rect.minY),options:[])
    ctx.restoreGState()
}
func icon(_ width:Int) -> CGImage {
    let c = CGContext(data:nil,width:width,height:width,bitsPerComponent:8,bytesPerRow:width*4,space:rgb,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale=CGFloat(width)/1024
    c.scaleBy(x:scale,y:scale)
    let rect = CGRect(x:96,y:96,width:832,height:832)
    let tile = CGPath(roundedRect:rect,cornerWidth:195,cornerHeight:195,transform:nil)
    c.saveGState()
    c.setShadow(offset:CGSize(width:0,height:-16*scale),blur:22*scale,color:color(0x000000,0.32))
    c.setFillColor(color(0x151C20));c.addPath(tile);c.fillPath()
    c.restoreGState()
    shape(c,rect,195,0x34444B,0x131B21)
    c.addPath(tile);c.setLineWidth(4);c.setStrokeColor(color(0xffffff,0.2));c.strokePath()
    shape(c,CGRect(x:162,y:275,width:700,height:474),68,0xFF9C54,0xF0522B)
    if width >= 32 {
        for i in 0..<8 {
            for y in [195,777] {
                shape(c,CGRect(x:180+i*87,y:y,width:55,height:51),12,0x0E1419,0x536163)
            }
        }
    }
    for x in [308,536] {
        c.saveGState()
        c.translateBy(x:CGFloat(x),y:0)
        let p=CGMutablePath()
        p.move(to:CGPoint(x:34,y:365))
        p.addCurve(to:CGPoint(x:93,y:481),control1:CGPoint(x:53,y:395),control2:CGPoint(x:88,y:432))
        p.addLine(to:CGPoint(x:38,y:481))
        p.addQuadCurve(to:CGPoint(x:0,y:520),control:CGPoint(x:0,y:481))
        p.addLine(to:CGPoint(x:0,y:619))
        p.addQuadCurve(to:CGPoint(x:38,y:657),control:CGPoint(x:0,y:657))
        p.addLine(to:CGPoint(x:136,y:657))
        p.addQuadCurve(to:CGPoint(x:174,y:619),control:CGPoint(x:174,y:657))
        p.addLine(to:CGPoint(x:174,y:523))
        p.addCurve(to:CGPoint(x:111,y:371),control1:CGPoint(x:174,y:456),control2:CGPoint(x:141,y:403))
        p.addQuadCurve(to:CGPoint(x:96,y:365),control:CGPoint(x:106,y:365))
        p.closeSubpath()
        c.setShadow(offset:CGSize(width:0,height:-5*scale),blur:9*scale,color:color(0x60321A,0.24))
        c.setFillColor(color(0xFFFCF2));c.addPath(p);c.fillPath()
        c.restoreGState()
    }
    return c.makeImage()!
}
for n in [16,32,128,256,512] {
    for multiplier in [1,2] {
        let file = "icon_\(n)x\(n)" + (multiplier==2 ? "@2x" : "")+".png"
        let d = CGImageDestinationCreateWithURL(destination.appendingPathComponent(file) as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(d,icon(n*multiplier),nil)
        if !CGImageDestinationFinalize(d) { exit(1) }
    }
}

func length(_ n: Int) -> Data {
    var value = UInt32(n).bigEndian
    return withUnsafeBytes(of:&value) { Data($0) }
}
// PNG-based ICNS elements in 1x / 2x pairs.
let tags = ["icp4","ic11","icp5","ic12","ic07","ic13","ic08","ic14","ic09","ic10"]
var body = Data()
for (i,n) in [16,32,128,256,512].enumerated() {
    for m in 0...1 {
        let file = "icon_\(n)x\(n)" + (m==1 ? "@2x" : "")+".png"
        let blob = try Data(contentsOf:destination.appendingPathComponent(file))
        body += Data(tags[2*i+m].utf8) + length(blob.count+8) + blob
    }
}
try (Data("icns".utf8)+length(body.count+8)+body).write(to:destination.deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))
