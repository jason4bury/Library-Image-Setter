<#
.SYNOPSIS
    Library Image Setter - Put your own pictures on the libraries in Jellyfin, Emby and Plex.

.DESCRIPTION
    PowerShell/WPF tool for setting library pictures on Jellyfin, Emby and Plex.

    One tab per server. Each lists the server's libraries (Films, TV Shows, Music ...) with the picture they
    have now, and matches each one to a picture in your logos folder by name (TV_Logo.png goes with "TV Shows",
    Cinema_Logo.jpg with "Films" or "Movies"). Pick another picture if the match is wrong, then set it on the
    server, one library at a time or all the matched ones at once. Before a picture is replaced or removed, the
    old one is saved in the Backups folder, and "Put old picture back" puts it back.

    Jellyfin and Emby: GET /Library/VirtualFolders, and GET/POST/DELETE /Items/{ItemId}/Images/Primary
    (the picture is sent as base64, as both servers expect). Plex shows a fixed picture for each kind of
    library and has no way for apps to change it, so the Plex tab only shows the libraries.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Library Image Setter v<version>\" release folders, their zips and
                                        "Library Image Setter.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Library Image Setter (server keys are encrypted for your Windows account)

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Library Image Setter v<version>".
$script:AppName     = 'Library Image Setter'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for setting library pictures on Jellyfin, Emby and Plex'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Library-Image-Setter'
$script:IsPrivate   = $false   # public tool: settings and data in %APPDATA%\<App Name>
$script:AppId       = 'jason4bury.Library-Image-Setter'   # taskbar ID; the shortcut made by New-LibraryImageSetterShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Library Image Setter v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git)
       or a release folder (each version has its own, so data kept there would be left behind). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
$script:BackupDir    = Join-Path $script:DataDir 'Backups'
foreach ($d in $script:DataDir, $script:BackupDir) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Security, System.Net.Http

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7     # the middle dot between details
$script:Kinds = @('Plex', 'Jellyfin', 'Emby')
$script:LogoExt = @('.jpg', '.jpeg', '.png', '.webp')

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function ConvertTo-Image {
    <# A frozen BitmapImage from picture bytes (decoded no wider than -Width, 0 = full size), or $null. #>
    param([byte[]]$Bytes, [int]$Width = 0)
    if (-not $Bytes -or $Bytes.Length -lt 8) { return $null }
    try {
        $img = New-Object Windows.Media.Imaging.BitmapImage
        $img.BeginInit()
        $img.StreamSource = New-Object IO.MemoryStream (, $Bytes)
        $img.CacheOption  = 'OnLoad'
        if ($Width -gt 0) { $img.DecodePixelWidth = $Width }
        $img.EndInit(); $img.Freeze()
        return $img
    } catch { return $null }   # not a picture: the caller shows none
}

function Get-ImageFromFile {
    param([string]$Path, [int]$Width = 0)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (ConvertTo-Image ([IO.File]::ReadAllBytes($Path)) $Width) } catch { return $null }   # unreadable file: shown with no picture
}

function Get-AssetImage([string]$Name) {
    $path = Join-Path $script:AssetsDir $Name
    if ($Name -like '*.ico' -and (Test-Path -LiteralPath $path)) { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    return (Get-ImageFromFile $path)
}

function Get-SafeName([string]$Name) {
    <# A library name that can be part of a file name. #>
    $bad = [IO.Path]::GetInvalidFileNameChars()
    $t = -join ($Name.ToCharArray() | ForEach-Object { if ($bad -contains $_) { '_' } else { $_ } })
    $t = $t.Trim().TrimEnd('.')
    if (-not $t) { $t = 'Library' }
    return $t
}

# ---------------------------------------------------------------------------
#  Settings: settings.json in the data folder. Keys and tokens are encrypted
#  with Windows' DPAPI, so only your Windows account on this PC can read them.
# ---------------------------------------------------------------------------
function Protect-Secret([string]$Text) {
    if (-not $Text) { return '' }
    $b = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($Text), $null, 'CurrentUser')
    return [Convert]::ToBase64String($b)
}

function Unprotect-Secret([string]$Text) {
    if (-not $Text) { return '' }
    try { return [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($Text), $null, 'CurrentUser')) }
    catch { Write-AppLog 'A saved key could not be read (saved by another Windows account or PC?). Type it again in Settings.'; return '' }
}

function Get-AppSetting {
    $s = [ordered]@{ Look = 'System'; Logos = ''; Tab = 'Jellyfin'; Window = ''
                     PlexUrl = ''; PlexKey = ''; JellyfinUrl = ''; JellyfinKey = ''; EmbyUrl = ''; EmbyKey = '' }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { [pscustomobject]$script:Settings | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-ServerSetup([string]$Kind) {
    <# The address and key for one server, the key decrypted, or $null when it isn't set up. #>
    $url = "$($script:Settings["${Kind}Url"])".Trim().TrimEnd('/')
    $key = Unprotect-Secret $script:Settings["${Kind}Key"]
    if (-not $url -or -not $key) { return $null }
    return @{ Kind = $Kind; Url = $url; Key = $key }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or Follow Windows (used from the next start). Cobalt.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#11151C'; Card = '#1A1F29'; Line = '#2F3848'; ScrollThumb = '#2F3848'; Ink = '#E5EAF3'; Soft = '#98A2B5'; Accent = '#2B6CD4'; AccentInk = '#FFFFFF'; Link = '#86AEF0'
       Field = '#0F1219'; Hover = '#232B38'; Select = '#1E355C'; Good = '#5CC878'; Warn = '#E3A84A'; Bad = '#F07178'; Shade = '#0A0D12' }
} else {
    @{ Page = '#F2F5FA'; Card = '#FFFFFF'; Line = '#D6DDE9'; ScrollThumb = '#7F8898'; Ink = '#1A2130'; Soft = '#5A6476'; Accent = '#0047AB'; AccentInk = '#FFFFFF'; Link = '#0047AB'
       Field = '#FFFFFF'; Hover = '#EBF1FB'; Select = '#D2E0F6'; Good = '#1E7D3A'; Warn = '#9A5B00'; Bad = '#B3261E'; Shade = '#1B2230' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('LisDwm' -as [type])) { Add-Type -Namespace '' -Name 'LisDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][LisDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

function Get-Named($Window, [string]$Xaml) {
    <# Every x:Name in the XAML that the window has, as a hashtable. #>
    $h = @{}
    foreach ($m in [regex]::Matches($Xaml, 'x:Name="(\w+)"')) { $n = $m.Groups[1].Value; $el = $Window.FindName($n); if ($el) { $h[$n] = $el } }
    return $h
}

function Set-Zoom($Window, [switch]$Height) {
    <# Dialogs drawn as large as the main window on a big screen. #>
    if ($script:Zoom -le 1.01) { return }
    $Window.Content.LayoutTransform = New-Object Windows.Media.ScaleTransform $script:Zoom, $script:Zoom
    if (-not [double]::IsNaN($Window.Width)) { $Window.Width *= $script:Zoom }
    if ($Height -and -not [double]::IsNaN($Window.Height)) { $Window.Height = [math]::Min($Window.Height * $script:Zoom, [Windows.SystemParameters]::WorkArea.Height * 0.9) }
}

# Shared styles: rounded buttons (normal, small and accent), the Home Launcher's slim scroll bars,
# text boxes, tick boxes, drop-down lists, list rows, the pill buttons for the tabs, and sliders.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="6,0,0,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Height" Value="32"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="PasswordBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Height" Value="32"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="PasswordBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,10,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Grid Background="Transparent">
          <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Top" Margin="0,1,0,0">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Grid.Column="1" Margin="10,0,0,0" VerticalAlignment="Center">
            <ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/></Style></ContentPresenter.Resources>
          </ContentPresenter>
        </Grid>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Pill" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="17" Padding="18,7"><ContentPresenter VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter Property="Foreground" Value="{AccentInk}"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="{Accent}"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="E" Width="16" Height="16" Fill="{Accent}" Stroke="{Card}" StrokeThickness="2"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="E" Property="Width" Value="18"/><Setter TargetName="E" Property="Height" Value="18"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid Height="22" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="{Line}" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
            <Track.Thumb><Thumb Style="{StaticResource SlThumb}"/></Track.Thumb>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="16"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,2"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,14,0,4"/>
    </Style>
    <Style x:Key="Hint" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontSize" Value="13"/><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="LineHeight" Value="19"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/></ScrollViewer>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="80" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="80" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    Set-Zoom $w
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="460">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock x:Name="AboutBackups" TextWrapping="Wrap" Margin="0,6,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Link}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    Set-Zoom $w
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Library-Image-Setter.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutBackups').Text      = "Old pictures are saved in: $script:BackupDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

#region SERVERS
# ---------------------------------------------------------------------------
#  Talking to the servers
# ---------------------------------------------------------------------------
$script:Http = New-Object System.Net.Http.HttpClient
$script:Http.Timeout = [TimeSpan]::FromSeconds(20)
$script:DeviceId = 'LibraryImageSetter-' + ([Environment]::MachineName)

function Invoke-Server {
    <# One request to a server. Returns @{ Code; Bytes; Type; Text } (Code 0 when there was no answer). #>
    param([Parameter(Mandatory)][hashtable]$Server, [Parameter(Mandatory)][string]$Path, [string]$Method = 'GET',
          [string]$Body, [string]$ContentType)
    $url = $Server.Url.TrimEnd('/') + $Path
    $req = New-Object System.Net.Http.HttpRequestMessage ((New-Object System.Net.Http.HttpMethod $Method), $url)
    switch ($Server.Kind) {
        'Plex' {
            [void]$req.Headers.TryAddWithoutValidation('X-Plex-Token', $Server.Key)
            [void]$req.Headers.TryAddWithoutValidation('Accept', 'application/json')
        }
        default {
            # Jellyfin wants the MediaBrowser header; Emby (and older Jellyfin) read X-Emby-Token.
            [void]$req.Headers.TryAddWithoutValidation('X-Emby-Token', $Server.Key)
            if ($Server.Kind -eq 'Jellyfin') {
                [void]$req.Headers.TryAddWithoutValidation('Authorization', ('MediaBrowser Client="{0}", Device="{1}", DeviceId="{2}", Version="{3}", Token="{4}"' -f $script:AppName, [Environment]::MachineName, $script:DeviceId, $script:AppVersion, $Server.Key))
            }
            [void]$req.Headers.TryAddWithoutValidation('Accept', 'application/json, image/*')
        }
    }
    if ($Body) {   # a [string] parameter is never $null: empty means no body
        $req.Content = New-Object System.Net.Http.StringContent $Body
        if ($ContentType) { $req.Content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue $ContentType }
    }
    try {
        $resp = $script:Http.SendAsync($req).GetAwaiter().GetResult()
        $bytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $type = if ($resp.Content.Headers.ContentType) { $resp.Content.Headers.ContentType.MediaType } else { '' }
        $text = if ($type -match 'json|text|xml') { [Text.Encoding]::UTF8.GetString($bytes) } else { '' }
        return @{ Code = [int]$resp.StatusCode; Bytes = $bytes; Type = $type; Text = $text }
    } catch {
        $e = $_.Exception
        while ($e.InnerException) { $e = $e.InnerException }
        $msg = if ($e -is [Threading.Tasks.TaskCanceledException]) { 'no answer (timed out)' } else { $e.Message }
        return @{ Code = 0; Bytes = $null; Type = ''; Text = $msg }
    } finally { $req.Dispose() }
}

function Get-ProblemText($Result, [string]$Kind) {
    <# What went wrong, in words. #>
    switch ($Result.Code) {
        0 { return "$Kind didn't answer: $($Result.Text)" }
        401 { return "$Kind said the key is wrong (401). Check it in Settings." }
        403 { return "$Kind said this key isn't allowed to do that (403). Use an admin API key." }
        404 { return "$Kind said it isn't there (404)." }
        default { return "$Kind answered $($Result.Code)." }
    }
}

function Test-ServerSetup([hashtable]$Server) {
    <# A line saying whether the server answers and the key works. #>
    if ($Server.Kind -eq 'Plex') {
        $r = Invoke-Server $Server '/library/sections'
        if ($r.Code -eq 200) {
            $n = @((($r.Text | ConvertFrom-Json).MediaContainer.Directory)).Count
            return @{ Ok = $true; Text = "Works: Plex, $n libraries." }
        }
    } else {
        $r = Invoke-Server $Server '/System/Info'
        if ($r.Code -eq 200) {
            $i = $r.Text | ConvertFrom-Json
            $name = if ($i.ProductName) { $i.ProductName } else { $Server.Kind }
            return @{ Ok = $true; Text = "Works: $name $($i.Version) '$($i.ServerName)'." }
        }
    }
    return @{ Ok = $false; Text = (Get-ProblemText $r $Server.Kind) }
}

function Get-TypeText([string]$Kind, [string]$Type) {
    $map = @{ movies = 'Films'; movie = 'Films'; tvshows = 'TV shows'; show = 'TV shows'; music = 'Music'; artist = 'Music'
              musicvideos = 'Music videos'; homevideos = 'Home videos'; photos = 'Photos'; photo = 'Photos'; books = 'Books'
              boxsets = 'Collections'; playlists = 'Playlists'; livetv = 'Live TV'; audiobooks = 'Audiobooks' }
    if ($Type -and $map.ContainsKey($Type.ToLowerInvariant())) { return $map[$Type.ToLowerInvariant()] }
    if ($Type) { return $Type }
    return 'Mixed'
}

function Get-Library([hashtable]$Server) {
    <# The server's libraries: @{ Name; Id; Type; Thumb (Plex) }. Throws with a plain message when it can't. #>
    if ($Server.Kind -eq 'Plex') {
        $r = Invoke-Server $Server '/library/sections'
        if ($r.Code -ne 200) { throw (Get-ProblemText $r 'Plex') }
        return @(@(($r.Text | ConvertFrom-Json).MediaContainer.Directory) | Where-Object { $_ } | ForEach-Object {
            @{ Name = [string]$_.title; Id = [string]$_.key; Type = (Get-TypeText 'Plex' $_.type); Thumb = [string]$_.thumb }
        })
    }
    $r = Invoke-Server $Server '/Library/VirtualFolders'
    if ($r.Code -ne 200) { throw (Get-ProblemText $r $Server.Kind) }
    $list = $r.Text | ConvertFrom-Json   # Windows PowerShell hands a JSON list over as one object: foreach opens it up
    $out = @()
    foreach ($f in @($list)) {
        if (-not $f) { continue }
        $id = if ($f.ItemId) { [string]$f.ItemId } else { [string]$f.Id }
        if ($id) { $out += @{ Name = [string]$f.Name; Id = $id; Type = (Get-TypeText $Server.Kind $f.CollectionType); Thumb = '' } }
    }
    return $out
}

function Get-LibraryPicture([hashtable]$Server, [hashtable]$Library) {
    <# The library's picture as @{ Bytes; Type }, or $null when it has none. #>
    if ($Server.Kind -eq 'Plex') {
        if (-not $Library.Thumb) { return $null }
        $r = Invoke-Server $Server $Library.Thumb
    } else {
        $r = Invoke-Server $Server "/Items/$($Library.Id)/Images/Primary"
    }
    if ($r.Code -eq 200 -and $r.Bytes -and $r.Bytes.Length -gt 8 -and $r.Type -notmatch 'json|html|text') { return @{ Bytes = $r.Bytes; Type = $r.Type } }
    return $null
}

function Get-ExtForType([string]$Type) {
    switch -Regex ($Type) { 'png' { return '.png' } 'webp' { return '.webp' } 'gif' { return '.gif' } default { return '.jpg' } }
}

function Save-OldPicture([hashtable]$Server, [hashtable]$Library) {
    <# Saves the library's picture now into Backups\<server>\<library> <date>.<ext>. Returns the file, or '' when it has none. #>
    $pic = Get-LibraryPicture $Server $Library
    if (-not $pic) { return '' }
    $dir = Join-Path $script:BackupDir $Server.Kind
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $file = Join-Path $dir ('{0} {1}{2}' -f (Get-SafeName $Library.Name), (Get-Date).ToString('yyyy-MM-dd HHmmss'), (Get-ExtForType $pic.Type))
    [IO.File]::WriteAllBytes($file, $pic.Bytes)
    Write-AppLog "Saved the old picture of $($Server.Kind) '$($Library.Name)' as $file"
    return $file
}

function Get-OldPicture([string]$Kind, [string]$LibraryName) {
    <# The newest saved picture for this library, or $null. #>
    $dir = Join-Path $script:BackupDir $Kind
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    $prefix = (Get-SafeName $LibraryName) + ' '
    return (Get-ChildItem -LiteralPath $dir -File | Where-Object {
            $_.Name.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and $_.BaseName.Substring($prefix.Length) -match '^\d{4}-\d\d-\d\d \d{6}$'
        } | Sort-Object Name -Descending | Select-Object -First 1)
}

function Get-UploadBytes([string]$Path) {
    <# The picture's bytes and type for the server. JPEG and PNG go as they are; anything else (WebP) is sent as PNG. #>
    $ext = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($ext -in '.jpg', '.jpeg') { return @{ Bytes = $bytes; Type = 'image/jpeg' } }
    if ($ext -eq '.png') { return @{ Bytes = $bytes; Type = 'image/png' } }
    $img = ConvertTo-Image $bytes
    if (-not $img) { throw "Windows can't read $([IO.Path]::GetFileName($Path)). For WebP pictures, install the WebP Image Extensions from the Microsoft Store, or save it as PNG." }
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
    $ms = New-Object IO.MemoryStream
    $enc.Save($ms)
    return @{ Bytes = $ms.ToArray(); Type = 'image/png' }
}

function Send-Picture([hashtable]$Server, [hashtable]$Library, [byte[]]$Bytes, [string]$Type) {
    $r = Invoke-Server $Server "/Items/$($Library.Id)/Images/Primary" -Method 'POST' -Body ([Convert]::ToBase64String($Bytes)) -ContentType $Type
    if ($r.Code -lt 200 -or $r.Code -ge 300) { throw (Get-ProblemText $r $Server.Kind) }
}

function Set-LibraryPicture([hashtable]$Server, [hashtable]$Library, [string]$Path) {
    <# Saves the old picture, then puts the new one on the library. Returns the backup file ('' when there was no old picture). #>
    if ($Server.Kind -eq 'Plex') { throw 'Plex doesn''t let apps change a library''s picture.' }
    $up = Get-UploadBytes $Path
    $old = Save-OldPicture $Server $Library
    Send-Picture $Server $Library $up.Bytes $up.Type
    Write-AppLog "Set the picture of $($Server.Kind) '$($Library.Name)' to $Path"
    return $old
}

function Remove-LibraryPicture([hashtable]$Server, [hashtable]$Library) {
    if ($Server.Kind -eq 'Plex') { throw 'Plex doesn''t let apps change a library''s picture.' }
    $old = Save-OldPicture $Server $Library
    $r = Invoke-Server $Server "/Items/$($Library.Id)/Images/Primary" -Method 'DELETE'
    if (($r.Code -lt 200 -or $r.Code -ge 300) -and $r.Code -ne 404) { throw (Get-ProblemText $r $Server.Kind) }
    Write-AppLog "Removed the picture of $($Server.Kind) '$($Library.Name)'"
    return $old
}

function Restore-LibraryPicture([hashtable]$Server, [hashtable]$Library) {
    <# Puts the newest saved picture back. The backup file is kept. #>
    $f = Get-OldPicture $Server.Kind $Library.Name
    if (-not $f) { throw "There's no saved picture for $($Library.Name)." }
    $type = switch ($f.Extension.ToLowerInvariant()) { '.png' { 'image/png' } '.webp' { 'image/webp' } '.gif' { 'image/gif' } default { 'image/jpeg' } }
    Send-Picture $Server $Library ([IO.File]::ReadAllBytes($f.FullName)) $type
    Write-AppLog "Put back the old picture of $($Server.Kind) '$($Library.Name)' from $($f.FullName)"
    return $f
}
#endregion SERVERS

#region MATCHING
# ---------------------------------------------------------------------------
#  Matching libraries to pictures by name
# ---------------------------------------------------------------------------
function Get-MatchKey([string]$Name) {
    <# A name boiled down for matching: case, underscores, hyphens and words like Logo or Favourite don't count,
       and Cinema/Films/Movies count as one, as do TV/TV Shows/Series. #>
    $t = ' ' + ($Name.ToLowerInvariant() -replace '&', ' and ' -replace '[_\-\.+]+', ' ' -replace '[^\p{L}\p{N} ]', '') + ' '
    $t = $t -replace '\b(logos?|favou?rites?|library|libraries|icons?|posters?|pictures?|images?|banners?|folder|my|the|our)\b', ' '
    $t = $t -replace '\b(tv shows?|tv series|tv programmes?|television|series|shows|programmes?)\b', ' tv '
    $t = $t -replace '\b(movies?|films?|cinema)\b', ' films '
    $t = $t -replace '\btv( tv)+\b', 'tv'
    return (($t -replace '\s+', ' ').Trim())
}

function Get-LogoFile {
    <# The pictures in the logos folder (and its subfolders), by name. #>
    $dir = "$($script:Settings.Logos)"
    if (-not $dir -or -not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $script:LogoExt -contains $_.Extension.ToLowerInvariant() } | Sort-Object FullName)
}

function Find-Logo([string]$LibraryName, $Logos) {
    <# The logo whose name matches the library's, or $null. The same name wins; otherwise the logo whose
       words are all in the library's name, where a word like Comedy counts for more than Films, TV or Music
       (so "Movies - Comedy" gets Favourite_Comedy, not Cinema_Logo). #>
    $key = Get-MatchKey $LibraryName
    if (-not $key) { return $null }
    $same = $Logos | Where-Object { (Get-MatchKey $_.BaseName) -eq $key } | Select-Object -First 1
    if ($same) { return $same }
    $libWords = @($key -split ' ')
    $general = @('films', 'tv', 'music', 'and')
    $best = $null; $bestScore = 0
    foreach ($l in $Logos) {
        $words = @((Get-MatchKey $l.BaseName) -split ' ' | Where-Object { $_ })
        if (-not $words.Count) { continue }
        if (@($words | Where-Object { $libWords -notcontains $_ }).Count) { continue }
        $score = 0; foreach ($w in $words) { $score += $(if ($general -contains $w) { 1 } else { 3 }) }
        if ($score -gt $bestScore) { $best = $l; $bestScore = $score }
    }
    return $best
}
#endregion MATCHING

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Library Image Setter puts your own pictures on the libraries in Jellyfin and Emby (the tiles for Films, TV Shows, Music and so on on the home screen). It takes them from a folder of pictures you keep, and matches each library to a picture by name.
## First time
1. Press Settings.
2. Logos folder: the folder where your library pictures are (JPG, PNG or WebP; pictures in its subfolders are used too). Browse... picks it.
3. For each server you have, type its address (such as http://localhost:8096 for Jellyfin or Emby, http://localhost:32400 for Plex) and its key, then press Test connection, which tries them and says whether they work.
4. Press Save. Settings stays open; Close when you're done.
If a server isn't set up yet, its tab says so: Open Settings there opens Settings.
## Where to find the keys
- Jellyfin: Dashboard, API Keys, + (any name).
- Emby: Settings, Advanced, API Keys, New API Key.
- Plex: your X-Plex-Token (Plex's support article "Finding an authentication token" shows where to find it).
Keys are encrypted for your Windows account and kept in %APPDATA%\Library Image Setter\settings.json.

=== Libraries and pictures
## The tabs
There's a tab for each server: Plex, Jellyfin and Emby. The left side lists the libraries on that server, each with the picture it has now, its name, what kind it is, and a line saying which picture matches it:
- Matched: TV_Logo.png (a picture in your folder matches the library's name).
- Picked: Comedy.png (you picked this one yourself).
- No match - pick one (nothing matched: click a picture on the right).
Refresh reads the libraries and the logos folder again.
## How matching works
Names are matched loosely. Capitals, underscores, hyphens and dots don't count, nor do words like Logo, Favourite, Library or Poster. Cinema, Films and Movies count as the same, and so do TV, TV Shows and Series.
- So Cinema_Logo.jpg matches a library called Films or Movies, TV_Logo.png matches TV Shows, and Favourite_Comedy.png matches Comedy.
- When no picture has the same name, the one whose words are all in the library's name is used, and a word like Comedy counts for more than Films, TV or Music: so Movies - Comedy gets Favourite_Comedy.png.
- If the match is wrong, click another picture.
## Setting a picture
Click a library. On the right, Now is its picture now and New is the one it will get.
- Find a logo narrows the pictures below by name (Clear empties it).
- Click a picture to pick it, then press Set this picture on Jellyfin (or Emby).
- Set all matched (at the top) sets the matched or picked picture on every library that has one, after asking.
- Remove picture takes the library's picture away, so the server goes back to its own.
The server may take a few seconds to show the new picture in its apps; refresh the page or restart the app if it still shows the old one.
## Putting the old picture back
Before a picture is replaced or removed, the old one is saved in %APPDATA%\Library Image Setter\Backups\<server>\ as <library> <date and time>.jpg (or .png).
- Put old picture back puts the newest saved one back on the library. The saved files are kept, so you can do it again.
- Open Backups folder shows them in File Explorer.

=== Servers
## Plex
Plex shows the same picture for every library of one kind (all film libraries look alike) and has no way for apps to change it, so the Plex tab only lists your libraries and the pictures Plex shows. Nothing on Plex is changed.
## Emby
Emby uses the same way of setting pictures as Jellyfin. This version was tested against Jellyfin's way of doing it; if something doesn't work on your Emby, please say so on GitHub.

=== More
## Settings
- The logos folder.
- The address and key of each server (each with a Test connection button).
- The look: Light, Dark or Follow Windows (used from the next start).
The window remembers its size and place, and which tab you were on.
## Keys
- F1: Help.
- F5: Refresh.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    Set-Zoom $w -Height
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

function Set-ClearButton($Box, $Button) {
    <# A Clear button beside a type-in box (or key box): empties it, and is only on when there's something to clear. #>
    $Button.Tag = $Box
    $Box.Tag = $Button
    if ($Box -is [Windows.Controls.PasswordBox]) {
        $Button.IsEnabled = [bool]$Box.Password
        $Box.Add_PasswordChanged({ $this.Tag.IsEnabled = [bool]$this.Password })
    } else {
        $Button.IsEnabled = [bool]$Box.Text
        $Box.Add_TextChanged({ $this.Tag.IsEnabled = [bool]$this.Text })
    }
    $Button.Add_Click({ $this.Tag.Clear(); [void]$this.Tag.Focus() })
}

# ---------------------------------------------------------------------------
#  Settings: logos folder, the servers and the look
# ---------------------------------------------------------------------------
function Show-Settings {
    $col = @'
      <Border Grid.Column="COL" Background="{Page}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="14,12" Margin="MARGIN">
        <StackPanel>
          <TextBlock Text="KIND" Style="{StaticResource Head}"/>
          <TextBlock Text="Address" Style="{StaticResource Label}" Margin="0,8,0,4"/>
          <DockPanel>
            <Button x:Name="StKINDUrlClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}"/>
            <Grid>
              <TextBox x:Name="StKINDUrl"/>
              <TextBlock x:Name="StKINDUrlHint" Text="HINT" Foreground="{Soft}" Margin="10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
          </DockPanel>
          <TextBlock Text="KEYNAME" Style="{StaticResource Label}" Margin="0,10,0,4"/>
          <DockPanel>
            <Button x:Name="StKINDKeyClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}"/>
            <PasswordBox x:Name="StKINDKey"/>
          </DockPanel>
          <TextBlock Text="WHERE" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
          <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
            <Button x:Name="StKINDTest" Content="Test connection" Style="{StaticResource Small}" Margin="0"/>
          </StackPanel>
          <TextBlock x:Name="StKINDResult" Style="{StaticResource Hint}" Margin="0,8,0,0"/>
        </StackPanel>
      </Border>
'@
    $cols = ''
    $i = 0
    foreach ($k in $script:Kinds) {
        $where = switch ($k) {
            'Plex' { 'Your X-Plex-Token. Plex only lists its libraries here: it has no way for apps to change their pictures.' }
            'Jellyfin' { 'Jellyfin: Dashboard, API Keys, +.' }
            'Emby' { 'Emby: Settings, Advanced, API Keys.' }
        }
        $hint = if ($k -eq 'Plex') { 'http://localhost:32400' } else { 'http://localhost:8096' }
        $keyName = if ($k -eq 'Plex') { 'Token' } else { 'API key' }
        $margin = if ($i -lt 2) { '0,0,12,0' } else { '0' }
        $cols += $col.Replace('COL', "$i").Replace('MARGIN', $margin).Replace('KINDUrl', "${k}Url").Replace('KINDKey', "${k}Key").Replace('KINDTest', "${k}Test").Replace('KINDResult', "${k}Result").Replace('KEYNAME', $keyName).Replace('KIND', $k).Replace('HINT', $hint).Replace('WHERE', $where)
        $i++
    }
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1040" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock Text="Settings" Style="{StaticResource Head}"/>
    <TextBlock Text="Logos folder (the pictures for your libraries: JPG, PNG or WebP, subfolders too)" Style="{StaticResource Label}"/>
    <DockPanel>
      <Button x:Name="StLogosBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}"/>
      <Button x:Name="StLogosClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}"/>
      <Grid>
        <TextBox x:Name="StLogos"/>
        <TextBlock x:Name="StLogosHint" Text="Choose the folder with your library pictures" Foreground="{Soft}" Margin="10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
      </Grid>
    </DockPanel>
    <TextBlock x:Name="StLogosNow" Style="{StaticResource Hint}" Margin="0,6,0,0"/>
    <TextBlock Text="Servers (fill in the ones you have)" Style="{StaticResource Label}" Margin="0,16,0,8"/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
COLUMNS
    </Grid>
    <TextBlock Text="Look (used the next time the app starts)" Style="{StaticResource Label}"/>
    <WrapPanel>
      <RadioButton x:Name="StLight" Style="{StaticResource Pill}" GroupName="Look" Content="Light"/>
      <RadioButton x:Name="StDark" Style="{StaticResource Pill}" GroupName="Look" Content="Dark"/>
      <RadioButton x:Name="StSystem" Style="{StaticResource Pill}" GroupName="Look" Content="Follow Windows"/>
    </WrapPanel>
    <TextBlock x:Name="StData" Style="{StaticResource Hint}" Margin="0,16,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="StSave" Content="Save" Style="{StaticResource Accent}" MinWidth="80"/>
        <Button x:Name="StClose" Content="Cancel" MinWidth="80" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Good}"/>
    </DockPanel>
  </StackPanel>
</Window>
'@.Replace('COLUMNS', $cols).Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $script:Window
    Set-Zoom $w
    $w.Title = "$script:AppName Settings"
    $f = Get-Named $w $x
    $script:StForm = $f
    $script:StSaved = $false

    $f.StLogos.Text = [string]$script:Settings.Logos
    Set-ClearButton $f.StLogos $f.StLogosClear
    $showLogos = {
        $sf = $script:StForm
        $p = $sf.StLogos.Text.Trim().Trim('"')
        $sf.StLogosHint.Visibility = if ($sf.StLogos.Text) { 'Collapsed' } else { 'Visible' }
        if (-not $p) { $sf.StLogosNow.Text = '' }
        elseif (Test-Path -LiteralPath $p -PathType Container) {
            $n = @(Get-ChildItem -LiteralPath $p -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $script:LogoExt -contains $_.Extension.ToLowerInvariant() }).Count
            $sf.StLogosNow.Text = "$n pictures in this folder."
        } else { $sf.StLogosNow.Text = 'That folder isn''t there.' }
    }
    & $showLogos
    $f.StLogos.Add_TextChanged({ $script:StForm.StMessage.Text = ''; & $showLogos })
    $f.StLogosBrowse.Add_Click({
        $dlg = New-Object HomeTools.FolderDialog
        $dlg.Description = 'Choose the folder with your library pictures'
        $dlg.ShowNewFolderButton = $false
        $cur = $script:StForm.StLogos.Text.Trim().Trim('"')
        if ($cur -and (Test-Path -LiteralPath $cur)) { $dlg.SelectedPath = $cur }
        if ($dlg.ShowDialog() -eq 'OK') { $script:StForm.StLogos.Text = $dlg.SelectedPath }
    })

    foreach ($k in $script:Kinds) {
        $u = $f["St${k}Url"]; $kb = $f["St${k}Key"]
        $u.Text = [string]$script:Settings["${k}Url"]
        $kb.Password = Unprotect-Secret $script:Settings["${k}Key"]
        $f["St${k}UrlHint"].Visibility = if ($u.Text) { 'Collapsed' } else { 'Visible' }
        $u.Add_TextChanged({ $n = $this.Name -replace '^St|Url$', ''; $script:StForm["St${n}UrlHint"].Visibility = if ($this.Text) { 'Collapsed' } else { 'Visible' }; $script:StForm.StMessage.Text = '' })
        Set-ClearButton $u $f["St${k}UrlClear"]
        Set-ClearButton $kb $f["St${k}KeyClear"]
        $f["St${k}Test"].Tag = $k
        $f["St${k}Test"].Add_Click({
            $k = $this.Tag; $sf = $script:StForm
            $res = $sf["St${k}Result"]
            $url = $sf["St${k}Url"].Text.Trim().TrimEnd('/'); $key = $sf["St${k}Key"].Password.Trim()
            if (-not $url -or -not $key) { $res.Foreground = Get-Brush 'Warn'; $res.Text = 'Type the address and the key first.'; return }
            if ($url -notmatch '^https?://') { $url = "http://$url" }
            $res.Foreground = Get-Brush 'Soft'; $res.Text = 'Trying...'
            [Windows.Window]::GetWindow($this).Dispatcher.Invoke([action] {}, 'Background')
            $t = Test-ServerSetup @{ Kind = $k; Url = $url; Key = $key }
            $res.Foreground = Get-Brush $(if ($t.Ok) { 'Good' } else { 'Bad' }); $res.Text = $t.Text
        })
    }
    switch ($script:Settings.Look) { 'Light' { $f.StLight.IsChecked = $true } 'Dark' { $f.StDark.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }
    $f.StData.Text = "Settings and data: $script:DataDir  $script:Dot  Keys are encrypted for your Windows account."

    $f.StSave.Add_Click({ Invoke-Safely {
        $sf = $script:StForm
        $p = $sf.StLogos.Text.Trim().Trim('"')
        if ($p -and -not (Test-Path -LiteralPath $p -PathType Container)) { $sf.StMessage.Foreground = Get-Brush 'Bad'; $sf.StMessage.Text = 'The logos folder isn''t there.'; return }
        foreach ($k in $script:Kinds) {
            $url = $sf["St${k}Url"].Text.Trim().TrimEnd('/')
            if ($url -and $url -notmatch '^https?://') { $url = "http://$url"; $sf["St${k}Url"].Text = $url }
            $script:Settings["${k}Url"] = $url
            $script:Settings["${k}Key"] = Protect-Secret $sf["St${k}Key"].Password.Trim()
        }
        $script:Settings.Logos = $p
        $script:Settings.Look = if ($sf.StLight.IsChecked) { 'Light' } elseif ($sf.StDark.IsChecked) { 'Dark' } else { 'System' }
        Save-AppSetting
        $script:StSaved = $true
        $sf.StClose.Content = 'Close'
        $sf.StMessage.Foreground = Get-Brush 'Good'; $sf.StMessage.Text = 'Saved.'
    } })
    $f.StClose.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    if ($script:StSaved) { Update-Tab -Reload }
}

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1400" Height="860" MinWidth="1200" MinHeight="700" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,12" MinHeight="64">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings"/>
          <Button x:Name="BtnHelp" Content="Help"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" LineHeight="20" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>

    <DockPanel DockPanel.Dock="Top" Margin="18,16,18,0">
      <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <RadioButton x:Name="PillPlex" Style="{StaticResource Pill}" GroupName="Tab" Content="Plex" FontWeight="SemiBold"/>
        <RadioButton x:Name="PillJellyfin" Style="{StaticResource Pill}" GroupName="Tab" Content="Jellyfin" FontWeight="SemiBold"/>
        <RadioButton x:Name="PillEmby" Style="{StaticResource Pill}" GroupName="Tab" Content="Emby" FontWeight="SemiBold"/>
      </StackPanel>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
        <Button x:Name="BtnRefresh" Content="Refresh" ToolTip="Read the libraries and the logos folder again (F5)"/>
        <Button x:Name="BtnSetAll" Content="Set all matched" Style="{StaticResource Accent}" Margin="0" IsEnabled="False"/>
      </StackPanel>
      <TextBlock x:Name="TxtServer" Foreground="{Soft}" VerticalAlignment="Center" Margin="10,0,12,0" TextTrimming="CharacterEllipsis"/>
    </DockPanel>

    <Grid Margin="18,14,18,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="1.15*" MinWidth="380"/><ColumnDefinition Width="400"/><ColumnDefinition Width="*" MinWidth="360"/></Grid.ColumnDefinitions>

      <DockPanel>
        <StackPanel DockPanel.Dock="Top">
          <TextBlock Text="Libraries" FontSize="20" FontWeight="SemiBold"/>
          <TextBlock x:Name="TxtLibSummary" Foreground="{Soft}" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="6" Margin="0,12,0,0">
          <Grid>
            <StackPanel x:Name="PanelEmpty" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="40" Visibility="Collapsed">
              <TextBlock Text="&#xE968;" FontFamily="Segoe MDL2 Assets" FontSize="40" Foreground="{Soft}" HorizontalAlignment="Center"/>
              <TextBlock x:Name="TxtEmpty" Foreground="{Soft}" FontSize="15" TextWrapping="Wrap" TextAlignment="Center" Margin="0,12,0,0" MaxWidth="420"/>
              <Button x:Name="BtnEmptySettings" Content="Open Settings" Style="{StaticResource Accent}" HorizontalAlignment="Center" Margin="0,14,0,0"/>
            </StackPanel>
            <ListBox x:Name="LstLibs" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <Border Width="160" Height="90" Background="{Shade}" CornerRadius="4" Margin="0,0,14,0" ClipToBounds="True">
                    <Grid>
                      <TextBlock Text="No picture" Foreground="#9AA3B2" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      <Image Source="{Binding Thumb}" Stretch="UniformToFill" RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Grid>
                  </Border>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock Text="{Binding Name}" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Text="{Binding TypeText}" Foreground="{Soft}" FontSize="13" Margin="0,2,0,0"/>
                    <TextBlock Text="{Binding Status}" Foreground="{Binding StatusBrush}" FontSize="13" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                  </StackPanel>
                </DockPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </Border>
      </DockPanel>

      <Border Grid.Column="1" Margin="14,0,0,0" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="18,16,18,18">
            <TextBlock x:Name="TxtSelName" Text="Pick a library" Style="{StaticResource Head}" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="TxtSelType" Style="{StaticResource Hint}" TextTrimming="CharacterEllipsis"/>
            <Border x:Name="PanelPlexNote" Background="{Page}" BorderBrush="{Warn}" BorderThickness="1" CornerRadius="6" Padding="12,8" Margin="0,10,0,0" Visibility="Collapsed">
              <TextBlock TextWrapping="Wrap" Text="Plex doesn't let apps change a library's picture: it shows the same picture for every library of one kind. This tab only shows your Plex libraries. Nothing on Plex is changed."/>
            </Border>
            <TextBlock Text="Now" Foreground="{Soft}" FontSize="13" Margin="0,12,0,4"/>
            <Border Height="164" Background="{Shade}" CornerRadius="6" ClipToBounds="True">
              <Grid>
                <TextBlock x:Name="TxtNowNone" Text="No picture" Foreground="#9AA3B2" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                <Image x:Name="ImgNow" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
              </Grid>
            </Border>
            <StackPanel x:Name="PanelChange">
            <DockPanel Margin="0,12,0,4">
              <TextBlock x:Name="TxtNewName" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="13" TextTrimming="CharacterEllipsis" MaxWidth="250"/>
              <TextBlock Text="New" Foreground="{Soft}" FontSize="13"/>
            </DockPanel>
            <Border Height="164" Background="{Shade}" CornerRadius="6" ClipToBounds="True">
              <Grid>
                <TextBlock x:Name="TxtNewNone" Text="Pick a picture" Foreground="#9AA3B2" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                <Image x:Name="ImgNew" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
              </Grid>
            </Border>
            <Button x:Name="BtnSet" Content="Set this picture" Style="{StaticResource Accent}" HorizontalAlignment="Stretch" Padding="14,11" FontSize="15" Margin="0,14,0,0" IsEnabled="False"/>
            <WrapPanel Margin="0,10,0,0">
              <Button x:Name="BtnRemove" Content="Remove picture" Style="{StaticResource Small}" Margin="0,0,6,6" IsEnabled="False" ToolTip="Take the library's picture away (the old one is saved first)"/>
              <Button x:Name="BtnRestore" Content="Put old picture back" Style="{StaticResource Small}" Margin="0,0,6,6" IsEnabled="False"/>
              <Button x:Name="BtnBackups" Content="Open Backups folder" Style="{StaticResource Small}" Margin="0,0,0,6"/>
            </WrapPanel>
            <TextBlock x:Name="TxtRestoreNote" Style="{StaticResource Hint}" FontSize="12" Margin="0,2,0,0"/>
            </StackPanel>
          </StackPanel>
        </ScrollViewer>
      </Border>

      <Border Grid.Column="2" Margin="14,0,0,0" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8">
        <DockPanel Margin="18,16,18,18">
          <StackPanel DockPanel.Dock="Top">
            <TextBlock Text="Your pictures" Style="{StaticResource Head}"/>
            <TextBlock x:Name="TxtLogoCount" Style="{StaticResource Hint}" TextTrimming="CharacterEllipsis"/>
            <TextBlock Text="Find a logo" Style="{StaticResource Label}" Margin="0,10,0,4"/>
            <DockPanel>
              <Button x:Name="BtnFindClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}"/>
              <Grid>
                <TextBox x:Name="TxtFind"/>
                <TextBlock x:Name="TxtFindHint" Text="Type part of a picture's name" Foreground="{Soft}" Margin="10,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
              </Grid>
            </DockPanel>
          </StackPanel>
          <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="2" Margin="0,10,0,0">
            <Grid>
              <TextBlock x:Name="TxtNoLogos" Foreground="{Soft}" TextWrapping="Wrap" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="20"/>
              <ListBox x:Name="LstLogos" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
                <ListBox.ItemTemplate><DataTemplate>
                  <StackPanel Width="150" ToolTip="{Binding Path}">
                    <Border Height="84" Background="{Shade}" CornerRadius="4" ClipToBounds="True">
                      <Image Source="{Binding Thumb}" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Border>
                    <TextBlock Text="{Binding Name}" FontSize="12" Margin="0,4,0,0" TextTrimming="CharacterEllipsis" HorizontalAlignment="Center"/>
                  </StackPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </Grid>
          </Border>
        </DockPanel>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

# The rows of the two lists. A small C# class, because WPF can't show a picture held in a PowerShell object.
if (-not ('LisItem' -as [type])) {
    Add-Type -TypeDefinition @"
public class LisItem {
    public string Name { get; set; }
    public string TypeText { get; set; }
    public string Status { get; set; }
    public object StatusBrush { get; set; }
    public object Thumb { get; set; }
    public object Lib { get; set; }
    public byte[] NowBytes { get; set; }
    public string NewPath { get; set; }
    public string Path { get; set; }
    public string BaseName { get; set; }
}
"@
}
$script:Libs = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:LogoItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:AllLogos = @()      # every picture in the logos folder: @{ Name; Path; Thumb; Key }
$script:Zoom = 1.0
$script:Tab = 'Jellyfin'
$script:Server = $null      # the server on the tab now (@{ Kind; Url; Key }), or $null when it isn't set up
$script:Picks = @{}         # pictures picked by hand this time, by "<server>|<library id>"

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; [void](Show-AppMessage "Something went wrong:`n$($_.Exception.Message)`n`nDetails are in $script:LogPath") }
}

function Wait-Paint {
    <# Lets the window draw (the status line, the wait cursor) before slow work. #>
    $script:Window.Dispatcher.Invoke([action] {}, 'Background')
}

function Read-LogoFolder {
    <# Reads the logos folder into $script:AllLogos, with small pictures for the grid. #>
    $script:AllLogos = @(Get-LogoFile | ForEach-Object {
        New-Object LisItem -Property @{ Name = $_.Name; Path = $_.FullName; BaseName = $_.BaseName; Thumb = (Get-ImageFromFile $_.FullName 220) }
    })
}

function Update-LogoGrid {
    <# Shows the pictures whose names hold the find text, and selects the library's picture among them. #>
    $ui = $script:UI
    $find = $ui.TxtFind.Text.Trim()
    $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }
    $script:LoadingLogos = $true
    $script:LogoItems.Clear()
    foreach ($l in $script:AllLogos) { if (-not $find -or $l.Name.IndexOf($find, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $script:LogoItems.Add($l) } }
    $lib = $ui.LstLibs.SelectedItem
    $ui.LstLogos.SelectedItem = $null
    if ($lib -and $lib.NewPath) {
        $ui.LstLogos.SelectedItem = ($script:LogoItems | Where-Object { $_.Path -eq $lib.NewPath } | Select-Object -First 1)
        if ($ui.LstLogos.SelectedItem) { $ui.LstLogos.ScrollIntoView($ui.LstLogos.SelectedItem) }
    }
    $script:LoadingLogos = $false
    $ui.TxtLogoCount.Text = if ($script:Settings.Logos) { "$($script:AllLogos.Count) pictures in the folder '$(Split-Path -Leaf $script:Settings.Logos)'" } else { 'No logos folder yet' }
    if (-not $script:Settings.Logos) { $ui.TxtNoLogos.Text = 'Choose your logos folder in Settings: the pictures in it show here.' }
    elseif (-not (Test-Path -LiteralPath $script:Settings.Logos)) { $ui.TxtNoLogos.Text = "The logos folder isn't there:`n$($script:Settings.Logos)" }
    elseif (-not $script:AllLogos.Count) { $ui.TxtNoLogos.Text = 'There are no JPG, PNG or WebP pictures in the logos folder.' }
    elseif (-not $script:LogoItems.Count) { $ui.TxtNoLogos.Text = "No picture's name has '$find' in it." }
    else { $ui.TxtNoLogos.Text = '' }
}

function New-LibRow([hashtable]$Lib, $Pic) {
    <# One row of the library list. #>
    $pickKey = "$($script:Tab)|$($Lib.Id)"
    $match = Find-Logo $Lib.Name $script:AllLogos
    $picked = if ($script:Picks.ContainsKey($pickKey)) { $script:Picks[$pickKey] } else { '' }
    if ($script:Tab -eq 'Plex') { $status = 'Plex shows its own picture'; $tone = 'Soft'; $newPath = '' }
    elseif ($picked) { $status = "Picked: $([IO.Path]::GetFileName($picked))"; $tone = 'Link'; $newPath = $picked }
    elseif ($match) { $status = "Matched: $($match.Name)"; $tone = 'Good'; $newPath = $match.Path }
    else { $status = 'No match - pick one'; $tone = 'Warn'; $newPath = '' }
    [byte[]]$bytes = $null; if ($Pic) { $bytes = $Pic.Bytes }
    return (New-Object LisItem -Property @{
        Name = $Lib.Name; TypeText = $Lib.Type; Lib = $Lib; Status = $status; StatusBrush = (Get-Brush $tone)
        Thumb = (ConvertTo-Image $bytes 320); NowBytes = $bytes; NewPath = $newPath
    })
}

function Update-Row([int]$Index, [switch]$Reread) {
    <# Draws one library's row again (reading its picture from the server again with -Reread). #>
    if ($Index -lt 0 -or $Index -ge $script:Libs.Count) { return }
    $old = $script:Libs[$Index]
    $pic = if ($Reread) { Get-LibraryPicture $script:Server $old.Lib } elseif ($old.NowBytes) { @{ Bytes = $old.NowBytes } } else { $null }
    $row = New-LibRow $old.Lib $pic
    $sel = $script:UI.LstLibs.SelectedIndex -eq $Index
    $script:Libs[$Index] = $row
    if ($sel) { $script:UI.LstLibs.SelectedIndex = $Index }
}

function Update-Tab([switch]$Reload) {
    <# Shows the libraries of the server on the tab. #>
    $ui = $script:UI
    $kind = $script:Tab
    $script:Libs.Clear()
    $ui.PanelPlexNote.Visibility = if ($kind -eq 'Plex') { 'Visible' } else { 'Collapsed' }
    $ui.PanelChange.Visibility = if ($kind -eq 'Plex') { 'Collapsed' } else { 'Visible' }
    $ui.BtnSetAll.Visibility = $ui.PanelChange.Visibility
    $ui.BtnSet.Content = "Set this picture on $kind"
    $script:Server = Get-ServerSetup $kind
    if ($Reload -or -not $script:LogosRead) { Read-LogoFolder; $script:LogosRead = $true }
    if (-not $script:Server) {
        $ui.TxtServer.Text = "$kind isn't set up"
        $ui.TxtLibSummary.Text = ''
        $ui.TxtEmpty.Text = "$kind isn't set up yet. Open Settings and type its address and key, then press Save."
        $ui.PanelEmpty.Visibility = 'Visible'
        Update-Selection; Update-LogoGrid
        Set-Status "Add $kind in Settings to see its libraries."
        return
    }
    $ui.PanelEmpty.Visibility = 'Collapsed'
    $ui.TxtServer.Text = "$kind  $script:Dot  $($script:Server.Url)"
    Set-Status "Reading the libraries on $kind..."
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    Wait-Paint
    try {
        $libs = Get-Library $script:Server
        foreach ($l in $libs) { $script:Libs.Add((New-LibRow $l (Get-LibraryPicture $script:Server $l))) }
    } catch {
        $ui.TxtEmpty.Text = "Couldn't read the libraries on ${kind}:`n$($_.Exception.Message)"
        $ui.PanelEmpty.Visibility = 'Visible'
        $ui.TxtLibSummary.Text = ''
        Set-Status "Couldn't read the libraries on $kind. Check the address and key in Settings." 'Bad'
        Write-AppLog "Reading $kind libraries: $($_.Exception.Message)"
        return
    } finally { $script:Window.Cursor = $null }
    if ($script:Libs.Count) { $ui.LstLibs.SelectedIndex = 0 }
    Update-Summary
    Update-Selection; Update-LogoGrid
    if ($kind -eq 'Plex') { Set-Status "$($script:Libs.Count) libraries on Plex. Plex doesn't let apps change their pictures, so this tab only shows them." }
    else { Set-Status "$($script:Libs.Count) libraries on $kind. Click one, check the New picture, then press Set this picture." }
}

function Update-Summary {
    $n = $script:Libs.Count
    $m = @($script:Libs | Where-Object { $_.NewPath }).Count
    $script:UI.TxtLibSummary.Text = if ($script:Tab -eq 'Plex') { "$n libraries" } else { "$n libraries  $script:Dot  $m with a picture to set" }
    $script:UI.BtnSetAll.IsEnabled = ($script:Tab -ne 'Plex' -and $m -gt 0)
}

function Update-Selection {
    <# The right side: the selected library's picture now and the new one. #>
    $ui = $script:UI
    $row = $ui.LstLibs.SelectedItem
    $plex = $script:Tab -eq 'Plex'
    if (-not $row) {
        $ui.TxtSelName.Text = if ($script:Libs.Count) { 'Pick a library' } else { 'No library' }
        $ui.TxtSelType.Text = ''; $ui.ImgNow.Source = $null; $ui.ImgNew.Source = $null; $ui.TxtNewName.Text = ''
        $ui.TxtNowNone.Visibility = 'Visible'; $ui.TxtNewNone.Visibility = 'Visible'
        $ui.BtnSet.IsEnabled = $false; $ui.BtnRemove.IsEnabled = $false; $ui.BtnRestore.IsEnabled = $false; $ui.TxtRestoreNote.Text = ''
        return
    }
    $ui.TxtSelName.Text = $row.Name
    $ui.TxtSelType.Text = "$($row.TypeText)  $script:Dot  $($row.Status)"
    $ui.ImgNow.Source = ConvertTo-Image $row.NowBytes 700
    $ui.TxtNowNone.Visibility = if ($ui.ImgNow.Source) { 'Collapsed' } else { 'Visible' }
    $ui.ImgNew.Source = if ($row.NewPath) { Get-ImageFromFile $row.NewPath 700 } else { $null }
    $ui.TxtNewNone.Visibility = if ($ui.ImgNew.Source) { 'Collapsed' } else { 'Visible' }
    $ui.TxtNewNone.Text = if ($plex) { 'Not on Plex' } else { 'Pick a picture on the right' }
    $ui.TxtNewName.Text = if ($row.NewPath) { [IO.Path]::GetFileName($row.NewPath) } else { '' }
    $ui.BtnSet.IsEnabled = (-not $plex -and [bool]$row.NewPath)
    $ui.BtnRemove.IsEnabled = (-not $plex -and [bool]$row.NowBytes)
    $old = if ($plex) { $null } else { Get-OldPicture $script:Tab $row.Name }
    $ui.BtnRestore.IsEnabled = [bool]$old
    $ui.TxtRestoreNote.Text = if ($old) { "Saved old picture: $($old.Name)" } elseif ($plex) { '' } else { 'The old picture is saved before it''s replaced, so you can put it back.' }
}

function Set-Selected {
    <# Sets the New picture on the selected library. #>
    $ui = $script:UI
    $i = $ui.LstLibs.SelectedIndex
    $row = $ui.LstLibs.SelectedItem
    if (-not $row -or -not $row.NewPath) { return }
    Set-Status "Setting the picture on $($row.Name)..."
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait; Wait-Paint
    try { $old = Set-LibraryPicture $script:Server $row.Lib $row.NewPath; Update-Row $i -Reread }
    finally { $script:Window.Cursor = $null }
    Update-Summary; Update-Selection
    $saved = if ($old) { ' The old picture was saved, so Put old picture back can undo it.' } else { ' It had no picture before.' }
    Set-Status "$($row.Name) now has $([IO.Path]::GetFileName($row.NewPath)).$saved" 'Good'
}

function Set-AllMatched {
    $todo = @(for ($i = 0; $i -lt $script:Libs.Count; $i++) { if ($script:Libs[$i].NewPath) { $i } })
    if (-not $todo.Count) { return }
    $names = ($todo | ForEach-Object { "$($script:Libs[$_].Name): $([IO.Path]::GetFileName($script:Libs[$_].NewPath))" }) -join "`n"
    if (-not (Show-AppMessage "Set these pictures on $($script:Tab)?`n`n$names`n`nThe old pictures are saved first, so you can put them back." -YesText 'Set them' -NoText 'Cancel')) { return }
    $done = 0; $bad = @()
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        foreach ($i in $todo) {
            $row = $script:Libs[$i]
            Set-Status "Setting the picture on $($row.Name)..."; Wait-Paint
            try { [void](Set-LibraryPicture $script:Server $row.Lib $row.NewPath); $done++ }
            catch { $bad += "$($row.Name): $($_.Exception.Message)"; Write-AppLog "Set all: $($row.Name): $($_.Exception.Message)" }
            Update-Row $i -Reread
        }
    } finally { $script:Window.Cursor = $null }
    Update-Summary; Update-Selection
    if ($bad.Count) { [void](Show-AppMessage "$done set. These didn't work:`n`n$($bad -join "`n")"); Set-Status "$done set, $($bad.Count) didn't work." 'Warn' }
    else { Set-Status "$done pictures set on $($script:Tab). The old ones were saved first." 'Good' }
}

function Show-Tab([string]$Kind) {
    $script:Tab = $Kind
    $script:Settings.Tab = $Kind
    $script:UI.TxtFind.Clear()
    Update-Tab
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    # On a big screen everything is drawn larger too (text, buttons, lists), not just the window.
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $script:Zoom = $zoom
    $window.MinWidth = [Math]::Min($area.Width, $window.MinWidth * $zoom); $window.MinHeight = [Math]::Min($area.Height, $window.MinHeight * $zoom)
    $window.Width = [Math]::Min($area.Width, [Math]::Max($window.MinWidth, $area.Width * 0.8))
    $window.Height = [Math]::Min($area.Height, [Math]::Max($window.MinHeight, $area.Height * 0.85))
    # The size and place it had last time, if that's still on a screen.
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $icon = Get-AssetImage 'Library-Image-Setter.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = Get-Named $window $mainXaml
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Library-Image-Setter.png'
    $ui.LstLibs.ItemsSource = $script:Libs
    $ui.LstLogos.ItemsSource = $script:LogoItems
    Set-ClearButton $ui.TxtFind $ui.BtnFindClear

    $ui.PillPlex.Add_Checked({ Invoke-Safely { Show-Tab 'Plex' } })
    $ui.PillJellyfin.Add_Checked({ Invoke-Safely { Show-Tab 'Jellyfin' } })
    $ui.PillEmby.Add_Checked({ Invoke-Safely { Show-Tab 'Emby' } })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnEmptySettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnRefresh.Add_Click({ Invoke-Safely { Update-Tab -Reload } })
    $ui.BtnSetAll.Add_Click({ Invoke-Safely { Set-AllMatched } })
    $ui.LstLibs.Add_SelectionChanged({ Invoke-Safely { Update-Selection; Update-LogoGrid } })
    $ui.TxtFind.Add_TextChanged({ Invoke-Safely { Update-LogoGrid } })
    $ui.LstLogos.Add_SelectionChanged({ Invoke-Safely {
        if ($script:LoadingLogos) { return }
        $logo = $ui.LstLogos.SelectedItem; $i = $ui.LstLibs.SelectedIndex
        if (-not $logo -or $i -lt 0 -or $script:Tab -eq 'Plex') { return }
        $row = $script:Libs[$i]
        if ($row.NewPath -eq $logo.Path) { return }
        $script:Picks["$($script:Tab)|$($row.Lib.Id)"] = $logo.Path
        Update-Row $i
        Update-Summary; Update-Selection
        Set-Status "Picked $($logo.Name) for $($row.Name). Press Set this picture on $($script:Tab) to put it on the server."
    } })
    $ui.BtnSet.Add_Click({ Invoke-Safely { Set-Selected } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely {
        $i = $ui.LstLibs.SelectedIndex; $row = $ui.LstLibs.SelectedItem
        if (-not $row) { return }
        if (-not (Show-AppMessage "Remove the picture from $($row.Name) on $($script:Tab)?`n`nThe old picture is saved first, so you can put it back." -YesText 'Remove' -NoText 'Cancel')) { return }
        $script:Window.Cursor = [Windows.Input.Cursors]::Wait; Wait-Paint
        try { [void](Remove-LibraryPicture $script:Server $row.Lib); Update-Row $i -Reread } finally { $script:Window.Cursor = $null }
        Update-Summary; Update-Selection
        Set-Status "The picture was taken off $($row.Name). Put old picture back puts it back." 'Good'
    } })
    $ui.BtnRestore.Add_Click({ Invoke-Safely {
        $i = $ui.LstLibs.SelectedIndex; $row = $ui.LstLibs.SelectedItem
        if (-not $row) { return }
        $f = Get-OldPicture $script:Tab $row.Name
        if (-not $f) { return }
        if (-not (Show-AppMessage "Put the saved picture $($f.Name) back on $($row.Name)?" -YesText 'Put it back' -NoText 'Cancel')) { return }
        $script:Window.Cursor = [Windows.Input.Cursors]::Wait; Wait-Paint
        try { [void](Restore-LibraryPicture $script:Server $row.Lib); Update-Row $i -Reread } finally { $script:Window.Cursor = $null }
        Update-Summary; Update-Selection
        Set-Status "$($row.Name) has its old picture back ($($f.Name))." 'Good'
    } })
    $ui.BtnBackups.Add_Click({ Invoke-Safely {
        $d = Join-Path $script:BackupDir $script:Tab
        if (-not (Test-Path -LiteralPath $d)) { $d = $script:BackupDir }
        Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$d`""
    } })
    $window.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
        elseif ($e.Key -eq 'F5') { $e.Handled = $true; Invoke-Safely { Update-Tab -Reload } }
    })
    $window.Add_ContentRendered({
        if ($script:Started) { return }
        $script:Started = $true
        $t = if ($script:Kinds -contains $script:Settings.Tab) { $script:Settings.Tab } else { 'Jellyfin' }
        $ui["Pill$t"].IsChecked = $true
    })
    $window.Add_Closing({
        $b = $window.RestoreBounds
        if (-not $b.IsEmpty) { $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 }) }
        Save-AppSetting
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
