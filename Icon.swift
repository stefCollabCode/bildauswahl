import AppKit
import ImageIO

// Bildauswahl app icon: two photos on a teal tile, the front one ticked.
// Drawn at 1024 px on Apple's icon grid (824 px body, 100 px margin).
let size = 1024
let c = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat) -> CGColor { CGColor(srgbRed:r/255,green:g/255,blue:b/255,alpha:1) }
func rounded(_ rect:CGRect,_ radius:CGFloat) -> CGPath { CGPath(roundedRect:rect,cornerWidth:radius,cornerHeight:radius,transform:nil) }

// Work with y pointing down, like most drawing tools.
c.translateBy(x:0,y:1024); c.scaleBy(x:1,y:-1)

// Tile with a soft drop shadow and a vertical gradient.
let body = rounded(CGRect(x:100,y:100,width:824,height:824),185)
c.saveGState()
c.setShadow(offset:CGSize(width:0,height:-14),blur:28,color:CGColor(gray:0,alpha:0.35))
c.addPath(body); c.setFillColor(rgb(15,118,110)); c.fillPath()
c.restoreGState()
c.saveGState()
c.addPath(body); c.clip()
let gradient = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:[rgb(45,180,165),rgb(13,90,95)] as CFArray,locations:[0,1])!
c.drawLinearGradient(gradient,start:CGPoint(x:512,y:100),end:CGPoint(x:512,y:924),options:[])
c.restoreGState()

// Back photo, tilted to the left.
c.saveGState()
c.translateBy(x:470,y:480); c.rotate(by:-12*CGFloat.pi/180)
c.addPath(rounded(CGRect(x:-230,y:-180,width:460,height:360),30)); c.setFillColor(rgb(168,220,212)); c.fillPath()
c.restoreGState()

// Front photo: white border, sky, sun and two hills.
let photo = CGRect(x:290,y:350,width:470,height:370)
c.addPath(rounded(photo,30)); c.setFillColor(rgb(255,255,255)); c.fillPath()
let picture = photo.insetBy(dx:26,dy:26)
c.saveGState()
c.addPath(rounded(picture,12)); c.clip()
c.setFillColor(rgb(203,232,245)); c.fill(picture)
c.setFillColor(rgb(255,196,77)); c.fillEllipse(in:CGRect(x:370,y:420,width:80,height:80))
c.setFillColor(rgb(74,160,140))
c.move(to:CGPoint(x:420,y:694)); c.addLine(to:CGPoint(x:590,y:480)); c.addLine(to:CGPoint(x:760,y:694)); c.closePath(); c.fillPath()
c.setFillColor(rgb(33,110,105))
c.move(to:CGPoint(x:290,y:694)); c.addLine(to:CGPoint(x:430,y:550)); c.addLine(to:CGPoint(x:570,y:694)); c.closePath(); c.fillPath()
c.restoreGState()

// Tick badge at the lower right corner of the front photo.
c.setFillColor(rgb(255,255,255)); c.fillEllipse(in:CGRect(x:640,y:600,width:210,height:210))
c.setFillColor(rgb(240,100,73)); c.fillEllipse(in:CGRect(x:658,y:618,width:174,height:174))
c.setStrokeColor(rgb(255,255,255)); c.setLineWidth(26); c.setLineCap(.round); c.setLineJoin(.round)
c.move(to:CGPoint(x:703,y:708)); c.addLine(to:CGPoint(x:733,y:738)); c.addLine(to:CGPoint(x:789,y:676)); c.strokePath()

let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath:CommandLine.arguments[1]) as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(dst,c.makeImage()!,nil)
precondition(CGImageDestinationFinalize(dst))
