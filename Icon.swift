import AppKit
import ImageIO

// Bildauswahl app icon: an open photo book on a warm tile.
// Drawn at 1024 px on Apple's icon grid (824 px body, 100 px margin).
let size = 1024
let c = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> CGColor { CGColor(srgbRed:r/255,green:g/255,blue:b/255,alpha:1) }
func rounded(_ rect:CGRect,_ radius:CGFloat) -> CGPath { CGPath(roundedRect:rect,cornerWidth:radius,cornerHeight:radius,transform:nil) }

// Work with y pointing down, like most drawing tools.
c.translateBy(x:0,y:1024); c.scaleBy(x:1,y:-1)

// Tile with a soft drop shadow and a vertical gradient. macOS 14 and 15 do not mask icons, so the shape is part of the image.
let body = rounded(CGRect(x:100,y:100,width:824,height:824),185)
c.saveGState()
c.setShadow(offset:CGSize(width:0,height:-14),blur:28,color:CGColor(gray:0,alpha:0.35))
c.addPath(body); c.setFillColor(rgb(240,110,80)); c.fillPath()
c.restoreGState()
c.saveGState()
c.addPath(body); c.clip()
let gradient = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:[rgb(255,178,92),rgb(232,84,84)] as CFArray,locations:[0,1])!
c.drawLinearGradient(gradient,start:CGPoint(x:512,y:100),end:CGPoint(x:512,y:924),options:[])
c.restoreGState()

// One side of the open book. x counts from the spine outwards, side -1 is the left page.
func sheet(_ side:CGFloat,_ near:CGFloat,_ far:CGFloat,_ top:CGFloat,_ bottom:CGFloat) -> CGPath {
    func p(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:512+side*x,y:y) }
    let path=CGMutablePath(), w=far-near
    path.move(to:p(near,top+34))
    path.addCurve(to:p(far,top),control1:p(near+w*0.28,top-16),control2:p(near+w*0.62,top-14))
    path.addLine(to:p(far,bottom))
    path.addCurve(to:p(near,bottom+34),control1:p(near+w*0.62,bottom-14),control2:p(near+w*0.28,bottom-16))
    path.closeSubpath(); return path
}
// Cover boards behind the pages.
for side in [CGFloat(-1),1] { c.addPath(sheet(side,0,336,342,722)); c.setFillColor(rgb(122,34,62)); c.fillPath() }
// Pages, the right one a little darker so the fold is visible without a thin line.
c.addPath(sheet(-1,0,308,318,690)); c.setFillColor(rgb(255,255,255)); c.fillPath()
c.addPath(sheet(1,0,308,318,690)); c.setFillColor(rgb(250,238,228)); c.fillPath()

// Left page: a photo with sun and hills.
c.saveGState()
c.addPath(sheet(-1,40,268,362,640)); c.clip()
c.setFillColor(rgb(150,212,236)); c.fill(CGRect(x:200,y:300,width:320,height:420))
c.setFillColor(rgb(255,204,77)); c.fillEllipse(in:CGRect(x:282,y:400,width:78,height:78))
c.setFillColor(rgb(66,160,138))
c.move(to:CGPoint(x:300,y:700)); c.addLine(to:CGPoint(x:408,y:486)); c.addLine(to:CGPoint(x:540,y:700)); c.closePath(); c.fillPath()
c.setFillColor(rgb(28,104,102))
c.move(to:CGPoint(x:180,y:700)); c.addLine(to:CGPoint(x:300,y:540)); c.addLine(to:CGPoint(x:420,y:700)); c.closePath(); c.fillPath()
c.restoreGState()

// Right page: a heart, because only favourites get into the book.
c.setFillColor(rgb(232,84,84))
let x:CGFloat=664, y:CGFloat=600
c.move(to:CGPoint(x:x,y:y))
c.addCurve(to:CGPoint(x:x-98,y:y-122),control1:CGPoint(x:x-52,y:y-38),control2:CGPoint(x:x-98,y:y-76))
c.addCurve(to:CGPoint(x:x,y:y-146),control1:CGPoint(x:x-98,y:y-190),control2:CGPoint(x:x-22,y:y-200))
c.addCurve(to:CGPoint(x:x+98,y:y-122),control1:CGPoint(x:x+22,y:y-200),control2:CGPoint(x:x+98,y:y-190))
c.addCurve(to:CGPoint(x:x,y:y),control1:CGPoint(x:x+98,y:y-76),control2:CGPoint(x:x+52,y:y-38))
c.closePath(); c.fillPath()

let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[1]) as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dst,c.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dst))
