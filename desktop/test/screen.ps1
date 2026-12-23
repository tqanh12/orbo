# A picture of the app window as the screen shows it (film and page together), its child windows, and the average brightness.
param([int]$id,[string]$out)
Add-Type -AssemblyName System.Drawing
Add-Type -Name W -Namespace N -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h,IntPtr a,int x,int y,int w,int t,uint f);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,int[] r);
[DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h,uint c);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h,System.Text.StringBuilder s,int n);
'@
[void][N.W]::SetProcessDPIAware(); $h=(Get-Process -Id $id).MainWindowHandle
function Show-Kids($p,$d){ $c=[N.W]::GetWindow($p,5); while($c -ne 0){ $s=New-Object Text.StringBuilder 200; [void][N.W]::GetClassNameW($c,$s,200); $r=New-Object int[] 4; [void][N.W]::GetWindowRect($c,$r); (' '*$d)+$s+' '+($r -join ',')+' vis='+[N.W]::IsWindowVisible($c); Show-Kids $c ($d+2); $c=[N.W]::GetWindow($c,2) } }
Show-Kids $h 0
[void][N.W]::SetWindowPos($h,[IntPtr](-1),0,0,0,0,0x13); Start-Sleep -Milliseconds 500
$r=New-Object int[] 4; [void][N.W]::GetWindowRect($h,$r); $b=New-Object Drawing.Bitmap ($r[2]-$r[0]),($r[3]-$r[1]); $g=[Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($r[0],$r[1],0,0,$b.Size); $b.Save($out)
[void][N.W]::SetWindowPos($h,[IntPtr](-2),0,0,0,0,0x13)
$c=0; $t=0; for($x=20;$x -lt $b.Width;$x+=40){ for($y=60;$y -lt $b.Height;$y+=40){ $q=$b.GetPixel($x,$y); $t+=($q.R+$q.G+$q.B)/3; $c++ } }; 'brightness '+[int]($t/$c)
