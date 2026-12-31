import Vision
import CoreImage
import Foundation
let P3=CGColorSpace(name:CGColorSpace.extendedLinearDisplayP3)!, sRGB=CGColorSpace(name:CGColorSpace.sRGB)!
let ctx=CIContext(options:[.workingFormat:CIFormat.RGBAh,.workingColorSpace:P3])
let out=CommandLine.arguments[1]; let files=Array(CommandLine.arguments.dropFirst(2))
func ms(_ d:Duration)->String{String(format:"%.0f",Double(d.components.seconds)*1000+Double(d.components.attoseconds)/1e15)}
func toFull(_ m:CIImage,_ e:CGRect)->CIImage{ m.transformed(by:.init(scaleX:e.width/m.extent.width,y:e.height/m.extent.height)) }
extension CIImage{ func clamp01()->CIImage{applyingFilter("CIColorClamp",parameters:["inputMinComponents":CIVector(x:0,y:0,z:0,w:0),"inputMaxComponents":CIVector(x:1,y:1,z:1,w:1)])}
 func save(_ p:String){ try! ctx.writeJPEGRepresentation(of:self,to:URL(fileURLWithPath:p),colorSpace:sRGB,options:[kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption:0.92]) } }
let clock=ContinuousClock()
for f in files { let name=URL(fileURLWithPath:f).deletingPathExtension().lastPathComponent
 let im=CIImage(contentsOf:URL(fileURLWithPath:f),options:[.applyOrientationProperty:true])!, e=im.extent
 let cg=ctx.createCGImage(im,from:e,format:.RGBA8,colorSpace:sRGB)!
 let h=ImageRequestHandler(cg); var ob:InstanceMaskObservation?
 let t=try await clock.measure{ ob = try await h.perform(GenerateForegroundInstanceMaskRequest()) }
 guard let o=ob, !o.allInstances.isEmpty else { print(name,Int(e.width),"x",Int(e.height),"vision",ms(t),"ms: NO SUBJECT (observation \(ob==nil ? "nil":"empty"))"); continue }
 let low=CIImage(cvPixelBuffer:try o.generateMask(for:o.allInstances)); var sc:CIImage!
 let t2=try clock.measure{ sc=CIImage(cvPixelBuffer:try o.generateScaledMask(for:o.allInstances,scaledToImageFrom:h)) }
 let area={ (m:CIImage)->Float in var p=[Float](repeating:0,count:4); ctx.render(m.applyingFilter("CIAreaAverage",parameters:[kCIInputExtentKey:CIVector(cgRect:m.extent)]),toBitmap:&p,rowBytes:16,bounds:.init(x:0,y:0,width:1,height:1),format:.RGBAf,colorSpace:nil); return p[0]}
 print(name,"vision",ms(t),"ms, instances",o.allInstances.count,"low",Int(low.extent.width),"x",Int(low.extent.height),"scaled",Int(sc.extent.width),"in",ms(t2),"ms, area",String(format:"%.1f%%",area(low)*100))

 let small=im.transformed(by:.init(scaleX:1,y:1))
 func guided(_ r:Double,_ eps:Double)->CIImage{ let g=CIFilter(name:"CIGuidedFilter")!; g.setValue(low,forKey:"inputImage"); g.setValue(small,forKey:"inputGuideImage"); g.setValue(r,forKey:"inputRadius"); g.setValue(eps,forKey:"inputEpsilon"); return toFull(g.outputImage!.clamp01(),e).cropped(to:e) }
 // Trust the Vision mask except near its edge: clamp the refined mask between the eroded and dilated originals.
 func locked(_ m:CIImage,_ band:Double)->CIImage{
  let c=low.clampedToExtent()
  let lo=toFull(c.applyingFilter("CIMorphologyMinimum",parameters:["inputRadius":band]).applyingGaussianBlur(sigma:1).cropped(to:low.extent),e), hi=toFull(c.applyingFilter("CIMorphologyMaximum",parameters:["inputRadius":band]).applyingGaussianBlur(sigma:1).cropped(to:low.extent),e)
  return m.applyingFilter("CIMinimumCompositing",parameters:[kCIInputBackgroundImageKey:hi]).applyingFilter("CIMaximumCompositing",parameters:[kCIInputBackgroundImageKey:lo]).cropped(to:e) }
 let ms4:[(String,CIImage)]=[("eps1e-3",guided(4,0.001)),("eps1e-2",guided(4,0.01)),("locked1e-4",locked(guided(4,0.0001),6)),("locked1e-3",locked(guided(4,0.001),6))]
 let tt=clock.measure{ let mm=ms4[3].1; let x=ctx.createCGImage(mm,from:e,format:.RGBA8,colorSpace:sRGB); _=x }
 print("   locked full-size render",ms(tt),"ms")
 for (n,m) in ms4 { 
  let mm=m.applyingFilter("CIColorMatrix",parameters:["inputGVector":CIVector(x:1,y:0,z:0,w:0),"inputBVector":CIVector(x:1,y:0,z:0,w:0)])
  let dark=im.applyingFilter("CIExposureAdjust",parameters:["inputEV":-2.0])
  let graded=im.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:dark,kCIInputMaskImageKey:mm]).cropped(to:e)
  mm.cropped(to:e).save("\(out)/\(name)-\(n)-mask.jpg"); graded.save("\(out)/\(name)-\(n)-dark.jpg") }
}
