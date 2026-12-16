import Foundation
@main struct FolderFanPresentationTests {
 static func main() {
  var state=FolderFanPresentationState()
  let old=state.request()
  state.cancel()
  precondition(!state.accepts(old,isPresented:true),"A close must cancel the queued presentation")
  let current=state.request()
  precondition(!state.accepts(current,isPresented:false))
  precondition(state.accepts(current,isPresented:true))
  let newer=state.request()
  precondition(!state.accepts(current,isPresented:true))
  precondition(state.accepts(newer,isPresented:true))
  state.invalidate()
  precondition(!state.accepts(newer,isPresented:true))
  precondition(!state.accepts(state.request(),isPresented:true),"Dismantled presenters must never reopen")
  print("PASS: queued open/close/reopen and dismantled presentation lifecycle")
 }
}
