import AppKit
import ImageIO
import SwiftUI

// Bildauswahl app icon: an open book with one photo across both pages.
// Built like Apple's own icons: one idea, few large shapes, a plain gradient, light from above.
// Drawn at 1024 px on Apple's icon grid (824 px body, 100 px margin).
let size = 1024
let space = CGColorSpace(name:CGColorSpace.sRGB)!
let c = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ value:Int,_ alpha:CGFloat = 1) -> CGColor { CGColor(srgbRed:CGFloat(value>>16&255)/255,green:CGFloat(value>>8&255)/255,blue:CGFloat(value&255)/255,alpha:alpha) }
func fill(_ path:CGPath,_ colors:[CGColor],_ stops:[CGFloat],from:CGPoint,to:CGPoint) {
    c.saveGState(); c.addPath(path); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace:space,colors:colors as CFArray,locations:stops)!,start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    c.restoreGState()
}

// Work with y pointing down, like most drawing tools.
c.translateBy(x:0,y:1024); c.scaleBy(x:1,y:-1)

// Tile with the continuous corners of macOS. macOS 14 and 15 do not mask icons, so the shape is part of the image.
let tile = CGRect(x:100,y:100,width:824,height:824)
let body = RoundedRectangle(cornerRadius:185,style:.continuous).path(in:tile).cgPath
c.saveGState()
c.setShadow(offset:CGSize(width:0,height:-12),blur:24,color:CGColor(gray:0,alpha:0.3))
c.addPath(body); c.setFillColor(rgb(0x3A6FE0)); c.fillPath()
c.restoreGState()
let sky = [rgb(0x43C6FF),rgb(0x1E8BFF),rgb(0x1564F0)]
fill(body,sky,[0,0.55,1],from:CGPoint(x:512,y:100),to:CGPoint(x:512,y:924))
c.saveGState(); c.addPath(body); c.clip()

// One page of the open book. Side -1 is the left page, x counts from the spine.
func page(_ side:CGFloat,wide:CGFloat,top:CGFloat,tall:CGFloat,round r:CGFloat = 40) -> CGPath {
    func p(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:512+side*x,y:y) }
    let path = CGMutablePath(), fold:CGFloat = 62, lift:CGFloat = 0
    path.move(to:p(0,top+fold))
    path.addCurve(to:p(wide-r,top-lift),control1:p(wide*0.22,top-lift-6),control2:p(wide*0.58,top-lift-12))
    path.addQuadCurve(to:p(wide,top-lift+r),control:p(wide,top-lift))
    path.addLine(to:p(wide,top-lift+tall-r))
    path.addQuadCurve(to:p(wide-r,top-lift+tall),control:p(wide,top-lift+tall))
    path.addCurve(to:p(0,top+fold+tall),control1:p(wide*0.58,top-lift+tall-12),control2:p(wide*0.22,top-lift+tall-6))
    path.closeSubpath(); return path
}
// Glass pages behind, then the white ones in front. Each layer lets the one below shine through.
for (wide,top,alpha) in [(CGFloat(338),CGFloat(368),CGFloat(0.35)),(CGFloat(322),CGFloat(342),CGFloat(0.5))] {
    for side in [CGFloat(-1),1] { c.addPath(page(side,wide:wide,top:top,tall:360)); c.setFillColor(rgb(0xFFFFFF,alpha)); c.fillPath() }
}
for side in [CGFloat(-1),1] {
    let front = page(side,wide:304,top:314,tall:360)
    c.saveGState(); c.setShadow(offset:CGSize(width:0,height:-8),blur:22,color:rgb(0x1B2A6B,0.25)); c.addPath(front); c.setFillColor(rgb(0xFFFFFF)); c.fillPath(); c.restoreGState()
}
// The photo: evening sky, sun and two ridges, running over the fold.
let photo = CGMutablePath()
for side in [CGFloat(-1),1] { photo.addPath(page(side,wide:276,top:342,tall:304,round:18)) }
fill(photo,[rgb(0xFFD76B),rgb(0xFF9A6B),rgb(0xFF6F91)],[0,0.55,1],from:CGPoint(x:0,y:330),to:CGPoint(x:0,y:620))
c.saveGState(); c.addPath(photo); c.clip()
c.setFillColor(rgb(0xFFF6D8)); c.fillEllipse(in:CGRect(x:606,y:384,width:104,height:104))
func ridge(_ points:[CGPoint],_ top:Int,_ bottom:Int) {
    // Rounded peaks: each corner is cut by a curve.
    let path = CGMutablePath(); path.move(to:CGPoint(x:200,y:760)); path.addLine(to:points[0])
    for i in 1..<points.count-1 { path.addArc(tangent1End:points[i],tangent2End:points[i+1],radius:44) }
    path.addLine(to:points.last!); path.addLine(to:CGPoint(x:824,y:760)); path.closeSubpath()
    fill(path,[rgb(top),rgb(bottom)],[0,1],from:CGPoint(x:0,y:440),to:CGPoint(x:0,y:710))
}
ridge([CGPoint(x:200,y:640),CGPoint(x:400,y:424),CGPoint(x:560,y:600),CGPoint(x:824,y:720)],0x9B5DE5,0x6A3FD1)
ridge([CGPoint(x:300,y:760),CGPoint(x:470,y:640),CGPoint(x:640,y:510),CGPoint(x:824,y:680)],0x5B3CC4,0x34249B)
c.restoreGState()
// Soft shade at the fold, so the book opens without a drawn line.
for side in [CGFloat(-1),1] {
    fill(page(side,wide:304,top:314,tall:360),[rgb(0x14205A,0.3),rgb(0x14205A,0.06),rgb(0x14205A,0)],[0,0.3,0.7],from:CGPoint(x:512,y:0),to:CGPoint(x:512+side*304,y:0))
}
c.restoreGState()

// Thin light edge at the top of the tile, as if lit from above.
c.saveGState(); c.addPath(body); c.clip(); c.addPath(body); c.setLineWidth(7); c.replacePathWithStrokedPath(); c.clip()
c.drawLinearGradient(CGGradient(colorsSpace:space,colors:[rgb(0xFFFFFF,0.55),rgb(0xFFFFFF,0.05),rgb(0xFFFFFF,0.2)] as CFArray,locations:[0,0.45,1])!,start:CGPoint(x:512,y:100),end:CGPoint(x:512,y:924),options:[])
c.restoreGState()

let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[1]) as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dst,c.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dst))
