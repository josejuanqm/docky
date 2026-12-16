import os,pathlib,subprocess,sys
repo=pathlib.Path(__file__).resolve().parents[1]
from test_support import cache_root, build_environment, compiler_path, sdk_path
out=cache_root()/'tests/folder-fans';out.mkdir(parents=True,exist_ok=True)
text=(repo/'Docky/Services/TileStore.swift').read_text();a=text.index('    private static func parseFolderContentViewMode(');b=text.index('\n    private static func ',a+10)
mode=out/'FolderImportDeclaration.swift';mode.write_text('import Foundation\nenum FolderTileContentViewMode: String { case fan,grid,list }\nstruct FolderImportFixture {\n'+text[a:b]+'\nstatic func mode(_ raw: Any?) -> FolderTileContentViewMode { parseFolderContentViewMode(from: raw) }\n}\n')
env=build_environment()
compiler=compiler_path()
for name,inputs in [('FolderFanPresentationTests',[repo/'Docky/Models/FolderFanPresentationState.swift']),('FolderFanLayoutTests',[repo/'Docky/Models/FolderFanLayout.swift']),('FolderImportTests',[mode])]:
 binary=out/name
 subprocess.run([compiler,'-sdk',sdk_path(),'-module-cache-path',str(out/'ModuleCache'),*[str(x) for x in inputs],str(repo/'tests'/f'{name}.swift'),'-o',str(binary)],env=env,check=True)
 subprocess.run([str(binary)],check=True)
