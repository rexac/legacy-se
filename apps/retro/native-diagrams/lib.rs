//! C ABI for the UIKit client. No networking, logging, HTML or JS runtime.
use std::{panic::{catch_unwind, AssertUnwindSafe}, slice, sync::{Once, OnceLock}, time::Duration};
use merman::{MermaidConfig, OperationControl, PngRequest, Renderer};
use merman::svg::export::{NativeFontContext, RasterOptions, RasterSizeLimit, bundled_font_data};
static FONT_CONTEXT: OnceLock<Option<NativeFontContext>> = OnceLock::new();
static QUIET: Once = Once::new();
fn quiet() { QUIET.call_once(|| std::panic::set_hook(Box::new(|_| {}))); }
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_diagram_init_fonts(a:*const u8, alen:usize, b:*const u8, blen:usize) {
 quiet();let _=catch_unwind(AssertUnwindSafe(|| {FONT_CONTEXT.get_or_init(|| {
  let mut fonts=Vec::new();for (ptr,len) in [(a,alen),(b,blen)] {if !ptr.is_null() && len>0 && len<128*1024*1024 {fonts.push(unsafe{slice::from_raw_parts(ptr,len)}.to_vec());}}
  fonts.extend(bundled_font_data());NativeFontContext::from_font_bytes(fonts,Default::default(),&OperationControl::new()).map(|context|context.with_strict_glyph_coverage(true)).ok()
 });}));
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_diagram_png(source:*const u8, len:usize, dark:bool, output_len:*mut usize)->*mut u8 {
 if output_len.is_null(){return std::ptr::null_mut();}unsafe{*output_len=0};
 if source.is_null() || len==0 || len>50_000{return std::ptr::null_mut();}quiet();
 let result=catch_unwind(AssertUnwindSafe(|| -> Option<Vec<u8>> {
  let source=std::str::from_utf8(unsafe{slice::from_raw_parts(source,len)}).ok()?;
  let fonts=FONT_CONTEXT.get_or_init(||NativeFontContext::from_font_bytes(bundled_font_data(),Default::default(),&OperationControl::new()).ok()).clone()?;
  let config=MermaidConfig::from_value(serde_json::json!({"theme":if dark{"dark"}else{"default"},"fontFamily":"Arial, PingFang SC, sans-serif","securityLevel":"strict","flowchart":{"htmlLabels":false}}));
  let renderer=Renderer::builder().with_site_config(config).with_native_font_context(fonts).ok()?.build().ok()?;
  let options=RasterOptions {scale:2.,size_limit:RasterSizeLimit::new(Some(1536),Some(4096),Some(4_000_000)),..Default::default()};
  let image=renderer.render_png_with(source,PngRequest{svg:renderer.default_svg_request(),options},OperationControl::new().with_deadline(Duration::from_secs(5))).ok()?;
  Some(image.bytes().to_vec())
 }));
 match result {Ok(Some(bytes))=>{let bytes=bytes.into_boxed_slice();unsafe{*output_len=bytes.len()};Box::into_raw(bytes) as *mut u8},_=>std::ptr::null_mut()}
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_diagram_free(data:*mut u8,len:usize) {if !data.is_null() && len>0 {unsafe{drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(data,len)))}}}

fn markdown_kind(end:pulldown_cmark::TagEnd)->&'static str {
 use pulldown_cmark::TagEnd::*;
 match end {Paragraph=>"paragraph",Heading(_)=>"heading",BlockQuote(_)=>"quote",CodeBlock=>"codeblock",List(_)=>"list",Item=>"item",FootnoteDefinition=>"footnote",Table=>"table",TableHead=>"tablehead",TableRow=>"tablerow",TableCell=>"tablecell",Emphasis=>"emphasis",Strong=>"strong",Strikethrough=>"strike",Link=>"link",Image=>"image",_=>"other"}
}
/// CommonMark/GFM parsing only; the Objective-C client performs all drawing.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn lc_markdown_json(source:*const u8,len:usize,output_len:*mut usize)->*mut u8 {
 if output_len.is_null(){return std::ptr::null_mut();}unsafe{*output_len=0};if source.is_null()||len>1_000_000{return std::ptr::null_mut();}quiet();
 let result=catch_unwind(AssertUnwindSafe(||->Option<Vec<u8>>{
  use pulldown_cmark::{Event,Options,Parser,Tag,CodeBlockKind};use serde_json::json;
  let text=std::str::from_utf8(unsafe{slice::from_raw_parts(source,len)}).ok()?;
  let options=Options::ENABLE_TABLES|Options::ENABLE_FOOTNOTES|Options::ENABLE_STRIKETHROUGH|Options::ENABLE_TASKLISTS|Options::ENABLE_MATH;
  let mut events=Vec::new();
  for (event,range) in Parser::new_ext(text,options).into_offset_iter(){
   let entry=match event {
    Event::Start(tag)=>{let mut value=json!({"type":"start","kind":markdown_kind(tag.to_end())});match tag {
     Tag::Heading{level,..}=>value["level"]=json!(level as u32),Tag::CodeBlock(kind)=>value["language"]=json!(match kind {CodeBlockKind::Fenced(language)=>language.to_string(),_=>String::new()}),
     Tag::List(start)=>value["start"]=json!(start),Tag::Link{dest_url,..}=>value["url"]=json!(dest_url.as_ref()),Tag::Image{dest_url,..}=>{value["url"]=json!(dest_url.as_ref());value["startByte"]=json!(range.start);value["endByte"]=json!(range.end);},Tag::FootnoteDefinition(label)=>value["label"]=json!(label.as_ref()),_=>{}}
     value},
    Event::End(tag)=>json!({"type":"end","kind":markdown_kind(tag)}),
    Event::Text(text)=>json!({"type":"text","text":text.as_ref()}),Event::Code(text)=>json!({"type":"code","text":text.as_ref()}),
    Event::InlineMath(text)=>json!({"type":"math","text":text.as_ref(),"display":false}),Event::DisplayMath(text)=>json!({"type":"math","text":text.as_ref(),"display":true}),
    Event::SoftBreak=>json!({"type":"softbreak"}),Event::HardBreak=>json!({"type":"break"}),Event::Rule=>json!({"type":"rule"}),Event::TaskListMarker(done)=>json!({"type":"task","done":done}),
    Event::FootnoteReference(label)=>json!({"type":"text","text":format!("[{}]",label)}),
    Event::Html(text)|Event::InlineHtml(text)=>json!({"type":"text","text":text.as_ref()}),_=>continue};
   events.push(entry);if events.len()>100_000{return None;}
  }serde_json::to_vec(&events).ok()
 }));
 match result{Ok(Some(bytes))=>{let bytes=bytes.into_boxed_slice();unsafe{*output_len=bytes.len()};Box::into_raw(bytes) as *mut u8},_=>std::ptr::null_mut()}
}
