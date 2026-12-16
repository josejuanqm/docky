import Foundation
@main struct FolderImportTests {
 static func main() {
  guard FolderImportFixture.mode(NSNumber(value:1)) == .fan else { print("FAIL: system Dock fan (showas=1) was converted to grid");exit(1) }
  precondition(FolderImportFixture.mode(NSNumber(value:2)) == .grid)
  precondition(FolderImportFixture.mode(NSNumber(value:3)) == .list)
  precondition(FolderImportFixture.mode(nil) == .grid)
  print("PASS: imported fan/grid/list and unspecified-mode compatibility")
 }
}
