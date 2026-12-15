$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
[void][Reflection.Assembly]::LoadFrom('C:\Program Files\Autodesk\AutoCAD 2018\AcCui.dll')
$cs=[Autodesk.AutoCAD.Customization.CustomizationSection]::new()
$cs.MenuGroupName='EYEWEAR'
$mg=[Autodesk.AutoCAD.Customization.MacroGroup]::new('Eyewear',$cs.MenuGroup)
$aliases=New-Object System.Collections.Specialized.StringCollection
[void]$aliases.Add('POP1')
$pm=[Autodesk.AutoCAD.Customization.PopMenu]::new('Eyewear',$aliases,'EW_POP_MAIN',$cs.MenuGroup)
foreach($line in [IO.File]::ReadAllLines("$pwd\Eyewear.mnu")){
 if($line -match '^\[(.+)\](?:\^C\^C)?(\w+);'){
  $label=$matches[1]
  $id=$matches[2]
  $mm=[Autodesk.AutoCAD.Customization.MenuMacro]::new($mg,$label,$line.Substring($line.LastIndexOf(']')+1),"EW_$id")
  $entry=[Autodesk.AutoCAD.Customization.PopMenuItem]::new($mm,$label,$pm,-1)
 }elseif($line -eq '[--]'){
  $entry=[Autodesk.AutoCAD.Customization.PopMenuItem]::new($pm,-1)
 }
}
if(!$cs.SaveAs("$pwd\Native.cuix")){throw 'Save failed'}
$reopen=[Autodesk.AutoCAD.Customization.CustomizationSection]::new("$pwd\Native.cuix")
$items=$reopen.MenuGroup.PopMenus[0].PopMenuItems
$items | ForEach-Object {Write-Output "$($_.Name) $($_.MacroID)"}
if(@($items | Where-Object MacroID).Count -ne 23){throw 'wrong menu size'}
