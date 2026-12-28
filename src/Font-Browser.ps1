<#
.SYNOPSIS
    Font Browser - Preview folders of fonts in your own words, and install or remove them.

.DESCRIPTION
    PowerShell/WPF tool for previewing, installing and removing fonts.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Font Browser v<version>\" release folders, their zips and
                                        "Font Browser.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Font Browser

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Font Browser v<version>".
$script:AppName     = 'Font Browser'
$script:AppVersion  = '1.07'
$script:Description = 'PowerShell/WPF tool for previewing, installing and removing fonts'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Font-Browser'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Font-Browser'   # taskbar ID; the shortcut made by New-FontBrowserShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Font Browser v<version>\ (or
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
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic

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
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{ Look = 'Light'; Folders = @(); Size = 26 }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                $s[$p.Name] = switch ($p.Name) {
                    'Folders' { @(@($p.Value) | ForEach-Object { [string]$_ } | Where-Object { $_.Trim() }) }
                    'Size' { [int]$p.Value }
                    default { [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}
function Save-AppSetting {
    # The folders always go out as a list (an empty one included), never as an empty {}.
    $script:Settings.Folders = [string[]]@(@($script:Settings.Folders) | Where-Object { [string]$_ })
    try { [pscustomobject]$script:Settings | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#16131A'; Card = '#1E1A23'; Line = '#332D3B'; ScrollThumb = '#332D3B'; Ink = '#ECE6F2'; Soft = '#A79DB3'; Accent = '#B07CE0'; AccentInk = '#FFFFFF'
       Field = '#141117'; Hover = '#28222F'; Select = '#3A2B4D'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#1A161E' }
} else {
    @{ Page = '#F7F5F9'; Card = '#FFFFFF'; Line = '#E1DCE7'; ScrollThumb = '#91899A'; Ink = '#221C28'; Soft = '#665C70'; Accent = '#7B3FA8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#F3EDF8'; Select = '#E8DCF3'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#F0EBF4' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('FbDwm' -as [type])) { Add-Type -Namespace '' -Name 'FbDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][FbDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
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

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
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
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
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
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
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
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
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
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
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
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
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
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Font-Browser.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Font Browser shows folders of fonts (.ttf, .otf and .ttc), each one written in its own lettering, so you can see what they look like before installing them. It installs the ones you pick for your Windows user (no administrator needed) and removes ones you installed.
## 1. Add folders
- Add folder... adds a folder of fonts (folders inside it are read too). The first time a folder is read can take a little while (a box shows how far it's got); after that only new or changed fonts are read, so it opens straight away.
- Remove folder takes the selected one off the list; nothing on the disk is touched.
- Installed fonts lists the fonts already on this PC.
## 2. Look at them
- Each font is shown in your own words: type them in the sample box at the top, and move the size slider.
- Search finds a font by its name or file; Clear (or Esc) empties it.
- Pick a font to see it larger on the right: the whole alphabet, the numbers and your sample at several sizes, with its details (styles, version, maker and the file); Show the file shows it in File Explorer.
"Installed" means a font of that name is already on this PC: "for you" if it's installed for your Windows user, "for everyone" if it's in Windows' own Fonts folder.

=== Install and remove
## 3. Install
Pick one or more fonts (Ctrl or Shift + click) and press Install for me. They're copied into your own fonts folder and are ready in your apps straight away (an app that's already open may need restarting to see them). Fonts already installed are skipped.
## 4. Remove
On Installed fonts, or in a folder, pick fonts installed for you and press Remove. They're taken out of Windows and their files go to the Recycle Bin.
Fonts installed for everyone (in Windows' Fonts folder) need an administrator to remove, so Font Browser leaves them alone: use Windows Settings, Personalisation, Fonts for those.

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
## Opening Help
Press F1 (or the Help button) to open this Help.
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

#region FONTS
# ---------------------------------------------------------------------------
#  Fonts: reading files and folders, what's installed, installing and removing
#  (for this Windows user: their own fonts folder and registry key, no admin)
# ---------------------------------------------------------------------------
if (-not ('FbFonts' -as [type])) {
    Add-Type -Namespace '' -Name 'FbFonts' -MemberDefinition @'
[DllImport("gdi32.dll", CharSet = CharSet.Unicode)] public static extern int AddFontResourceW(string file);
[DllImport("gdi32.dll", CharSet = CharSet.Unicode)] public static extern int RemoveFontResourceW(string file);
[DllImport("user32.dll")] public static extern System.IntPtr SendMessageTimeoutW(System.IntPtr h, uint msg, System.IntPtr w, System.IntPtr l, uint flags, uint timeout, out System.IntPtr result);
'@
}
$script:FontTypes = '.ttf', '.otf', '.ttc'
$script:UserFontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
$script:UserFontKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
$script:SystemFontKey = 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
$script:SystemFontDir = Join-Path $env:SystemRoot 'Fonts'

function Get-FontName($Dict) {
    <# A name from a font's name table: English if it has one, else the first. #>
    if (-not $Dict -or $Dict.Count -eq 0) { return '' }
    foreach ($k in 'en-us', 'en-gb', 'en') { foreach ($kv in $Dict) { if ($kv.Key.Name -eq $k -or $kv.Key.IetfLanguageTag -eq $k) { return $kv.Value } } }
    foreach ($kv in $Dict) { return $kv.Value }
}

# ---- The cache: what was read from each font file, so only new or changed files are read again ----
$script:CachePath = Join-Path $script:DataDir 'fonts-cache.json'
$script:Cache = @{}
$script:CacheChanged = $false
$script:WeightConv = New-Object Windows.FontWeightConverter
$script:StyleConv = New-Object Windows.FontStyleConverter
$script:StretchConv = New-Object Windows.FontStretchConverter

function Import-FontCache {
    if (-not (Test-Path -LiteralPath $script:CachePath)) { return }
    try {
        foreach ($e in @(Get-Content -LiteralPath $script:CachePath -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })) {
            if ($e.File) { $script:Cache[$e.File.ToLowerInvariant()] = $e }
        }
    } catch { Write-AppLog "The font cache couldn't be read (it's made again): $($_.Exception.Message)"; $script:Cache = @{} }
}

function Save-FontCache {
    if (-not $script:CacheChanged) { return }
    try {
        # Only files that are still there.
        $keep = @($script:Cache.Values | Where-Object { Test-Path -LiteralPath $_.File })
        ConvertTo-Json -InputObject $keep -Depth 4 -Compress | Set-Content -LiteralPath $script:CachePath -Encoding UTF8
        $script:CacheChanged = $false
    } catch { Write-AppLog "The font cache couldn't be saved: $($_.Exception.Message)" }
}

function Get-CachedFamily([string]$Base, [string]$Source) {
    <# A FontFamily from what was saved: the base (the font's folder or file) and the name ("./#Family"). #>
    # ::new, not New-Object: a New-Object result is wrapped for PowerShell, and the list can't draw with a wrapped font.
    if ($Base) { return [Windows.Media.FontFamily]::new([Uri]::new($Base), $Source) }
    return [Windows.Media.FontFamily]::new($Source)
}
function Read-FontFile([string]$Path) {
    <# A font file, from the cache when the file hasn't changed since, else read from the file. #>
    $fi = Get-Item -LiteralPath $Path
    $stamp = "$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
    $e = $script:Cache[$Path.ToLowerInvariant()]
    if ($e -and $e.Stamp -eq $stamp -and $e.FamilyBase) {
        $info = [ordered]@{}
        foreach ($p in $e.Info.PSObject.Properties) { $info[$p.Name] = [string]$p.Value }
        return [pscustomobject]@{
            Name = $e.Name; Faces = $e.Faces; FaceList = @($e.FaceList); File = $Path; FileName = $fi.Name
            Folder = $fi.DirectoryName; Family = (Get-CachedFamily $e.FamilyBase $e.FamilySource); Info = $info; Glyphs = $e.Glyphs
            Installed = ''; InstalledText = ''; Line = ''; RegBase = $e.RegBase; FromFolder = $true
            Weight = $script:WeightConv.ConvertFromInvariantString($e.Weight); Style = $script:StyleConv.ConvertFromInvariantString($e.Style)
            Stretch = $script:StretchConv.ConvertFromInvariantString($e.Stretch)
        }
    }
    $item = Read-FontFileNow $Path
    if ($item) {
        $script:Cache[$Path.ToLowerInvariant()] = [pscustomobject]@{
            File = $Path; Stamp = $stamp; Name = $item.Name; Faces = $item.Faces; FaceList = @($item.FaceList); FamilySource = $item.Family.Source; FamilyBase = $(if ($item.Family.BaseUri) { $item.Family.BaseUri.AbsoluteUri } else { '' })
            Info = [pscustomobject]$item.Info; Glyphs = $item.Glyphs; RegBase = $item.RegBase
            Weight = $script:WeightConv.ConvertToInvariantString($item.Weight); Style = $script:StyleConv.ConvertToInvariantString($item.Style)
            Stretch = $script:StretchConv.ConvertToInvariantString($item.Stretch)
        }
        $script:CacheChanged = $true
    }
    return $item
}

function Read-FontFileNow([string]$Path) {
    <# A font file's family, styles and details, with a FontFamily to draw it with (without installing it). #>
    $uri = New-Object Uri $Path
    $faces = @()
    $family = $null; $glyph = $null
    $face1 = $null
    foreach ($tf in [Windows.Media.Fonts]::GetTypefaces($uri)) {
        $g = $null
        if (-not $tf.TryGetGlyphTypeface([ref]$g)) { continue }
        # Only the styles in this very file (WPF also lists ones from files beside it).
        if ($g.FontUri -and -not [string]::Equals($g.FontUri.LocalPath, $Path, [StringComparison]::OrdinalIgnoreCase)) { continue }
        if (-not $glyph) { $glyph = $g; $family = $tf.FontFamily; $face1 = $tf }
        $face = Get-FontName $g.FaceNames
        if (-not $face) { $face = Get-FontName $g.Win32FaceNames }
        if ($face -and $faces -notcontains $face) { $faces += $face }
    }
    if (-not $glyph) { return $null }
    # The typographic family (variable and multi-weight fonts give each weight its own Windows family name).
    $name = Get-FontName $glyph.FamilyNames
    if (-not $name) { $name = Get-FontName $glyph.Win32FamilyNames }
    # The name Windows lists it under ("Family Bold"), for the registry.
    $w32 = Get-FontName $glyph.Win32FamilyNames
    $w32Face = Get-FontName $glyph.Win32FaceNames
    $regBase = if ($w32Face -and $w32Face -notin 'Regular', 'Normal') { "$w32 $w32Face" } else { $w32 }
    if (-not $regBase) { $regBase = $name }
    if (-not $name) { $name = [IO.Path]::GetFileNameWithoutExtension($Path) }
    $info = [ordered]@{
        Version = Get-FontName $glyph.VersionStrings
        Maker = Get-FontName $glyph.ManufacturerNames
        Designer = Get-FontName $glyph.DesignerNames
        Copyright = Get-FontName $glyph.Copyrights
        Licence = Get-FontName $glyph.LicenseDescriptions
    }
    return [pscustomobject]@{
        Name = $name; Faces = ($faces -join ', '); FaceList = $faces; File = $Path; FileName = [IO.Path]::GetFileName($Path)
        Folder = Split-Path -Parent $Path; Family = $family; Info = $info; Glyphs = $glyph.GlyphCount
        Installed = ''; InstalledText = ''; Line = ''; RegBase = $regBase; FromFolder = $true
        Weight = $face1.Weight; Style = $face1.Style; Stretch = $face1.Stretch
    }
}

function Get-InstalledFonts {
    <# Installed font files: their registry names and files, for this user and for everyone. #>
    $list = New-Object Collections.Generic.List[object]
    foreach ($src in @(@($script:UserFontKey, 'you', $script:UserFontDir), @($script:SystemFontKey, 'everyone', $script:SystemFontDir))) {
        try { $props = Get-ItemProperty -LiteralPath $src[0] -ErrorAction Stop } catch { continue }   # no fonts installed this way yet: the registry key may not exist
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -like 'PS*') { continue }
            $file = [string]$p.Value
            if (-not $file) { continue }
            if (-not [IO.Path]::IsPathRooted($file)) { $file = Join-Path $src[2] $file }
            $list.Add([pscustomobject]@{ RegName = $p.Name; File = $file; For = $src[1]; Key = $src[0]; Family = ($p.Name -replace '\s*\((TrueType|OpenType|All res)\)\s*$', '') })
        }
    }
    return , $list
}

function Get-FontFamilyKey([string]$Name) { return ($Name -replace '[^\p{L}\p{N}]', '').ToLowerInvariant() }

function Set-InstalledMarks($Items) {
    <# Marks each font file as installed for you, for everyone, or not: by the same file, or the same name Windows lists it under. #>
    $installed = Get-InstalledFonts
    $script:InstalledFiles = $installed
    $byFile = @{}; $byName = @{}
    foreach ($i in $installed) {
        $leaf = [IO.Path]::GetFileName($i.File).ToLowerInvariant()
        if (-not $byFile.ContainsKey($leaf) -or $i.For -eq 'you') { $byFile[$leaf] = $i.For }
        $k = Get-FontFamilyKey $i.Family
        if (-not $byName.ContainsKey($k) -or $i.For -eq 'you') { $byName[$k] = $i.For }
    }
    foreach ($it in $Items) {
        $for = ''
        foreach ($i in $installed) { if ($i.File -eq $it.File) { $for = $i.For; break } }
        if (-not $for -and $byFile.ContainsKey($it.FileName.ToLowerInvariant())) { $for = $byFile[$it.FileName.ToLowerInvariant()] }
        if (-not $for -and $it.RegBase -and $byName.ContainsKey((Get-FontFamilyKey $it.RegBase))) { $for = $byName[(Get-FontFamilyKey $it.RegBase)] }
        $it.Installed = $for
        $it.InstalledText = switch ($for) { 'you' { 'Installed for you' } 'everyone' { 'Installed for everyone' } default { '' } }
        $it.Line = (@($it.Faces, $it.FileName) | Where-Object { $_ }) -join '  ·  '
    }
}
function Send-FontChange {
    <# Tells open apps the fonts changed. #>
    $r = [IntPtr]::Zero
    [void][FbFonts]::SendMessageTimeoutW([IntPtr]0xffff, 0x001D, [IntPtr]::Zero, [IntPtr]::Zero, 2, 1000, [ref]$r)
}

function Install-FontFile($Item) {
    <# Installs one font for this user: copied into their fonts folder and registered. Returns a note, or $null if fine. #>
    if ($Item.Installed) { return "$($Item.Name) is already installed." }
    if (-not (Test-Path -LiteralPath $script:UserFontDir)) { New-Item -ItemType Directory -Path $script:UserFontDir -Force | Out-Null }
    $dest = Join-Path $script:UserFontDir $Item.FileName
    if ((Test-Path -LiteralPath $dest) -and ((Get-Item -LiteralPath $dest).Length -ne (Get-Item -LiteralPath $Item.File).Length)) {
        $dest = Join-Path $script:UserFontDir ("{0}_{1}{2}" -f [IO.Path]::GetFileNameWithoutExtension($Item.FileName), [Guid]::NewGuid().ToString('N').Substring(0, 6), [IO.Path]::GetExtension($Item.FileName))
    }
    if (-not (Test-Path -LiteralPath $dest)) { Copy-Item -LiteralPath $Item.File -Destination $dest }
    $kind = if ([IO.Path]::GetExtension($dest) -eq '.otf') { 'OpenType' } else { 'TrueType' }
    $regName = "$($Item.RegBase) ($kind)"
    # Another file already registered under that name: this one gets its file name added.
    $existing = (Get-ItemProperty -LiteralPath $script:UserFontKey -Name $regName -ErrorAction SilentlyContinue).$regName
    if ($existing -and $existing -ne $dest) { $regName = "$($Item.RegBase) - $([IO.Path]::GetFileNameWithoutExtension($dest)) ($kind)" }
    if (-not (Test-Path -LiteralPath $script:UserFontKey)) { New-Item -Path $script:UserFontKey -Force | Out-Null }
    New-ItemProperty -LiteralPath $script:UserFontKey -Name $regName -Value $dest -PropertyType String -Force | Out-Null
    if ([FbFonts]::AddFontResourceW($dest) -eq 0) { return "$($Item.Name) was copied in, but Windows couldn't load it until you sign in again." }
    Write-AppLog "Installed $($Item.Name) from $($Item.File) as $dest"
    return $null
}

function Uninstall-FontFile($Item) {
    <# Removes a font installed for this user: out of Windows, its file to the Recycle Bin. Returns a note, or $null if fine. #>
    if ($Item.Installed -ne 'you') { return "$($Item.Name) is installed for everyone: remove it in Windows Settings, Fonts (needs an administrator)." }
    $done = $false
    # A font file from a folder: its own copy. A family on the installed list: every file of it installed for you.
    $mine = if ($Item.FromFolder) {
        @($script:InstalledFiles | Where-Object { $_.For -eq 'you' -and ($_.File -eq $Item.File -or [IO.Path]::GetFileName($_.File) -eq $Item.FileName) })
    } else {
        @($script:InstalledFiles | Where-Object { $_.For -eq 'you' -and ($_.File -eq $Item.File -or (Get-FontFamilyKey $_.Family) -like "$(Get-FontFamilyKey $Item.Name)*") })
    }
    foreach ($i in $mine) {
        [void][FbFonts]::RemoveFontResourceW($i.File)
        Remove-ItemProperty -LiteralPath $i.Key -Name $i.RegName -ErrorAction SilentlyContinue
        if ($i.File.StartsWith($script:UserFontDir, [StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $i.File)) {
            try { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($i.File, 'OnlyErrorDialogs', 'SendToRecycleBin') }
            catch { Write-AppLog "Couldn't recycle $($i.File): $($_.Exception.Message) (it goes when Windows lets go of it)" }
        }
        Write-AppLog "Removed $($i.RegName) ($($i.File))"
        $done = $true
    }
    if (-not $done) { return "$($Item.Name): its installed file wasn't found." }
    return $null
}
#endregion FONTS

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="800" MinWidth="980" MinHeight="580" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,24,0">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <TextBlock Text="Font Browser" FontSize="20" FontWeight="SemiBold" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="Size" Foreground="{Soft}" VerticalAlignment="Center" Margin="16,0,8,0"/>
          <Slider x:Name="SldSize" Width="150" Minimum="10" Maximum="64" Value="26" VerticalAlignment="Center" IsSnapToTickEnabled="True" TickFrequency="2"/>
          <TextBlock x:Name="TxtSize" Width="30" Foreground="{Soft}" VerticalAlignment="Center" Margin="8,0,0,0"/>
        </StackPanel>
        <Button x:Name="BtnClearSample" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" ToolTip="Clear your words (back to the usual sample)"/>
        <Grid VerticalAlignment="Center">
          <TextBox x:Name="TxtSample" Height="34" FontSize="15" ToolTip="Type your own words to see every font write them"/>
          <TextBlock x:Name="TxtSampleHint" Text="Type your own words here..." Foreground="{Soft}" VerticalAlignment="Center" Margin="11,0,0,0" IsHitTestVisible="False"/>
        </Grid>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" ToolTip="Help (F1)" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <ProgressBar x:Name="Progress" DockPanel.Dock="Bottom" Height="3" Foreground="{Accent}" Background="{Line}" BorderThickness="0" Visibility="Hidden"/>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="250"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="380"/></Grid.ColumnDefinitions>
      <!-- Where -->
      <Border Style="{StaticResource Card}">
        <DockPanel Margin="12">
          <TextBlock DockPanel.Dock="Top" Text="Fonts from" Style="{StaticResource Head}" Margin="4,2,0,10"/>
          <WrapPanel DockPanel.Dock="Bottom" Margin="0,8,0,0">
            <Button x:Name="BtnAddFolder" Content="Add folder..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
            <Button x:Name="BtnRemoveFolder" Content="Remove folder" Style="{StaticResource Small}" Margin="0,0,0,6" IsEnabled="False"/>
          </WrapPanel>
          <ListBox x:Name="LstSources" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
            <ListBox.ItemTemplate><DataTemplate>
              <StackPanel>
                <TextBlock Text="{Binding Title}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" ToolTip="{Binding Path}"/>
                <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
              </StackPanel>
            </DataTemplate></ListBox.ItemTemplate>
          </ListBox>
        </DockPanel>
      </Border>
      <!-- The fonts -->
      <DockPanel Grid.Column="2">
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnInstall" Content="Install for me" Style="{StaticResource Accent}" IsEnabled="False"/>
            <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" Margin="0" IsEnabled="False"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
            <Grid Width="240">
              <TextBox x:Name="TxtFind" Height="32" ToolTip="Find a font by its name or file"/>
              <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                <TextBlock Text="Find a font" Foreground="{Soft}" VerticalAlignment="Center"/>
              </StackPanel>
            </Grid>
            <Button x:Name="BtnClearFind" Content="Clear" Style="{StaticResource Small}" Height="32" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the find box (back to every font)"/>
          </StackPanel>
        </DockPanel>
        <TextBlock x:Name="TxtCount" DockPanel.Dock="Top" Foreground="{Soft}" Margin="2,0,0,8"/>
        <Border Style="{StaticResource Card}" Padding="6">
          <Grid>
            <TextBlock x:Name="TxtEmpty" Foreground="{Soft}" TextWrapping="Wrap" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="40"/>
            <Border x:Name="Busy" Panel.ZIndex="5" HorizontalAlignment="Center" VerticalAlignment="Center" Background="{Card}" BorderBrush="{Line}" BorderThickness="1"
                    CornerRadius="10" Padding="28,22" MinWidth="320" Visibility="Collapsed">
              <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="2" Opacity="0.18"/></Border.Effect>
              <StackPanel>
                <TextBlock x:Name="BusyText" Text="Reading your fonts..." FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center"/>
                <TextBlock x:Name="BusyNote" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,6,0,12"/>
                <ProgressBar x:Name="BusyBar" Height="6" Foreground="{Accent}" Background="{Line}" BorderThickness="0" IsIndeterminate="True"/>
              </StackPanel>
            </Border>
            <ListBox x:Name="LstFonts" BorderThickness="0" Background="Transparent" SelectionMode="Extended" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling" ScrollViewer.CanContentScroll="True">
              <ListBox.ItemTemplate><DataTemplate>
                <StackPanel>
                  <DockPanel>
                    <TextBlock DockPanel.Dock="Right" Text="{Binding InstalledText}" Foreground="{Good}" FontSize="12" Margin="12,0,4,0"/>
                    <TextBlock FontSize="12" Foreground="{Soft}" TextTrimming="CharacterEllipsis"><Run Text="{Binding Name, Mode=OneWay}" FontWeight="SemiBold" Foreground="{Ink}"/><Run Text="   "/><Run Text="{Binding Line, Mode=OneWay}"/></TextBlock>
                  </DockPanel>
                  <TextBlock Text="{Binding DataContext.Sample, RelativeSource={RelativeSource AncestorType=Window}}" FontFamily="{Binding Family}"
                             FontWeight="{Binding Weight}" FontStyle="{Binding Style}" FontStretch="{Binding Stretch}"
                             FontSize="{Binding DataContext.Size, RelativeSource={RelativeSource AncestorType=Window}}" TextTrimming="CharacterEllipsis" Margin="0,2,0,2"/>
                </StackPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </Border>
      </DockPanel>
      <!-- The picked font -->
      <Border Grid.Column="4" Style="{StaticResource Card}">
        <Grid>
          <TextBlock x:Name="TxtPick" Text="Pick a font to see it larger." Foreground="{Soft}" Margin="18" TextWrapping="Wrap"/>
          <ScrollViewer x:Name="PanelFont" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="18,14,18,16">
              <TextBlock x:Name="FnName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <TextBlock x:Name="FnInstalled" Foreground="{Good}" FontSize="12" Margin="0,2,0,0"/>
              <TextBlock x:Name="FnAlpha" FontSize="26" TextWrapping="Wrap" Margin="0,14,0,0" LineHeight="36"/>
              <TextBlock x:Name="FnSizes" TextWrapping="Wrap" Margin="0,12,0,0"/>
              <TextBlock Text="Details" Style="{StaticResource Label}" Margin="0,16,0,4"/>
              <TextBlock x:Name="FnInfo" TextWrapping="Wrap" FontSize="12.5" LineHeight="19"/>
              <WrapPanel Margin="0,12,0,0">
                <Button x:Name="BtnShowFile" Content="Show the file" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              </WrapPanel>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

$script:Fonts = New-Object Collections.Generic.List[object]   # the fonts from the picked source
$script:Reading = $null

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Show-Sources([string]$Select) {
    $ui = $script:UI
    $list = New-Object Collections.Generic.List[object]
    $list.Add([pscustomobject]@{ Title = 'Installed fonts'; Info = 'On this PC'; Path = '' })
    foreach ($f in @($script:Settings.Folders)) {
        if (-not [string]$f) { continue }
        $info = if (Test-Path -LiteralPath $f) { $f } else { 'Not found (unplugged?)' }
        $list.Add([pscustomobject]@{ Title = (Split-Path -Leaf $f); Info = $info; Path = $f })
    }
    $ui.LstSources.ItemsSource = $list
    $pick = $list | Where-Object { $_.Path -eq $Select } | Select-Object -First 1
    if (-not $pick) { $pick = $list[0] }
    $ui.LstSources.SelectedItem = $pick
}

function Start-Reading($Source) {
    <# Reads the fonts of a folder (or the installed ones) a few at a time, so the window stays usable. #>
    $ui = $script:UI
    $script:Fonts = New-Object Collections.Generic.List[object]
    $ui.LstFonts.ItemsSource = $null
    $files = @()
    if (-not $Source) { return }
    if ($Source.Path) {
        if (-not (Test-Path -LiteralPath $Source.Path)) { $ui.TxtEmpty.Text = "$($Source.Path) isn't there right now."; $ui.TxtEmpty.Visibility = 'Visible'; $ui.TxtCount.Text = ''; return }
        $files = @(Get-ChildItem -LiteralPath $Source.Path -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $script:FontTypes -contains $_.Extension.ToLowerInvariant() } | Sort-Object Name | ForEach-Object { $_.FullName })
    } else {
        # Installed fonts come from Windows' own list, each with its file from the registry where there is one.
        # The box goes up first and the reading waits until it has been drawn.
        Show-Busy 'Reading your installed fonts...' 'A moment while Windows lists them.'
        $script:Window.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::Background)
        $installed = Get-InstalledFonts
        $script:InstalledFiles = $installed
        foreach ($fam in [Windows.Media.Fonts]::SystemFontFamilies) {
            $name = $fam.Source
            if ($name -match '^(Global|Segoe MDL2|Segoe Fluent|Marlett)') { continue }
            $k = Get-FontFamilyKey $name
            $reg = @($installed | Where-Object { (Get-FontFamilyKey $_.Family) -like "$k*" })
            $mine = $reg | Where-Object { $_.For -eq 'you' } | Select-Object -First 1
            $file = if ($mine) { $mine.File } elseif ($reg.Count) { $reg[0].File } else { '' }
            $faces = @($fam.FamilyTypefaces | ForEach-Object { if ($_.AdjustedFaceNames.Count) { @($_.AdjustedFaceNames.Values)[0] } } | Where-Object { $_ } | Select-Object -Unique)
            $item = [pscustomobject]@{
                Name = $name; Faces = ($faces -join ', '); FaceList = $faces; File = $file; FileName = $(if ($file) { [IO.Path]::GetFileName($file) } else { '' })
                Folder = $(if ($file) { Split-Path -Parent $file } else { '' }); Family = $fam; Info = [ordered]@{}; Glyphs = ''
                Installed = $(if ($mine) { 'you' } else { 'everyone' }); InstalledText = ''; Line = ''
                Weight = [Windows.FontWeights]::Normal; Style = [Windows.FontStyles]::Normal; Stretch = [Windows.FontStretches]::Normal
            }
            $item.InstalledText = if ($mine) { 'Installed for you' } else { 'Installed for everyone' }
            $item.Line = (@($item.Faces, $item.FileName) | Where-Object { $_ }) -join '  ·  '
            $script:Fonts.Add($item)
        }
        $ui.Progress.Visibility = 'Hidden'
        Hide-Busy
        Show-Fonts
        return
    }
    if (-not $files.Count) {
        $ui.TxtEmpty.Text = if ($Source.Path) { 'No fonts (.ttf, .otf or .ttc) in this folder.' } else { 'No installed fonts were found.' }
        $ui.TxtEmpty.Visibility = 'Visible'; $ui.TxtCount.Text = ''; Update-Buttons; return
    }
    $ui.TxtEmpty.Visibility = 'Collapsed'
    $script:Reading = @{ Files = $files; At = 0; Source = $Source; Bad = 0 }
    Show-Busy "Reading $($files.Count) font files..." $Source.Title $files.Count
    $ui.Progress.Visibility = 'Visible'; $ui.Progress.IsIndeterminate = $false; $ui.Progress.Maximum = $files.Count; $ui.Progress.Value = 0
    $script:ReadTimer.Start()
}

function Step-Reading {
    $r = $script:Reading
    if (-not $r) { $script:ReadTimer.Stop(); return }
    $ui = $script:UI
    # Fonts already in the cache are quick, so many more go in each step.
    $end = [Math]::Min($r.Files.Count, $r.At + $(if ($script:Cache.Count) { 120 } else { 25 }))
    for (; $r.At -lt $end; $r.At++) {
        try { $f = Read-FontFile $r.Files[$r.At]; if ($f) { $script:Fonts.Add($f) } else { $r.Bad++ } }
        catch { $r.Bad++; Write-AppLog "Couldn't read $($r.Files[$r.At]): $($_.Exception.Message)" }
    }
    $ui.Progress.Value = $r.At
    $ui.TxtCount.Text = "Reading $($r.At) of $($r.Files.Count) font files..."
    $ui.BusyBar.Value = $r.At
    $ui.BusyText.Text = "Reading fonts: $($r.At) of $($r.Files.Count)"
    if ($r.At -lt $r.Files.Count) { return }
    $script:ReadTimer.Stop()
    $script:Reading = $null
    $ui.Progress.Visibility = 'Hidden'
    Hide-Busy
    Save-FontCache
    Set-InstalledMarks $script:Fonts
    Show-Fonts
    if ($r.Bad) { Set-Status "$($r.Bad) file(s) couldn't be read as fonts and were left out (see the log)." 'Warn' }
}

function Show-Busy([string]$Text, [string]$Note, [int]$Count = 0) {
    <# The "Reading ..." box over the font list. With a count, its bar fills as fonts are read. #>
    $ui = $script:UI
    $ui.BusyText.Text = $Text
    $ui.BusyNote.Text = $Note
    $ui.BusyNote.Visibility = if ($Note) { 'Visible' } else { 'Collapsed' }
    $ui.BusyBar.IsIndeterminate = $Count -le 0
    if ($Count -gt 0) { $ui.BusyBar.Maximum = $Count; $ui.BusyBar.Value = 0 }
    $ui.Busy.Visibility = 'Visible'
}

function Hide-Busy { $script:UI.Busy.Visibility = 'Collapsed' }

function Show-Fonts {
    $ui = $script:UI
    $words = @($ui.TxtFind.Text.ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $shown = @($script:Fonts | Where-Object {
        $all = "$($_.Name) $($_.Faces) $($_.FileName)".ToLowerInvariant()
        $ok = $true
        foreach ($w in $words) { if (-not $all.Contains($w)) { $ok = $false; break } }
        $ok
    } | Sort-Object Name, FileName)
    $ui.LstFonts.ItemsSource = $shown
    $inst = @($script:Fonts | Where-Object { $_.Installed }).Count
    $ui.TxtCount.Text = "$($script:Fonts.Count) fonts, $inst of them installed" + $(if ($words.Count) { ", $($shown.Count) match the search" } else { '' })
    $ui.TxtEmpty.Visibility = if ($shown.Count -or -not $script:Fonts.Count) { 'Collapsed' } else { 'Visible' }
    if (-not $shown.Count -and $script:Fonts.Count) { $ui.TxtEmpty.Text = 'No fonts match.' }
    Update-Buttons
}

function Show-Font($Item) {
    $ui = $script:UI
    if (-not $Item) { $ui.PanelFont.Visibility = 'Collapsed'; $ui.TxtPick.Visibility = 'Visible'; return }
    $ui.PanelFont.Visibility = 'Visible'; $ui.TxtPick.Visibility = 'Collapsed'
    $ui.FnName.Text = $Item.Name
    $ui.BtnShowFile.IsEnabled = [bool]$Item.File
    $ui.FnName.FontFamily = $Item.Family
    foreach ($t in $ui.FnName, $ui.FnAlpha) { $t.FontWeight = $Item.Weight; $t.FontStyle = $Item.Style; $t.FontStretch = $Item.Stretch }
    $ui.FnInstalled.Text = if ($Item.InstalledText) { $Item.InstalledText } else { 'Not installed' }
    $ui.FnInstalled.Foreground = Get-Brush $(if ($Item.Installed) { 'Good' } else { 'Soft' })
    $ui.FnAlpha.FontFamily = $Item.Family
    $ui.FnAlpha.Text = "ABCDEFGHIJKLM`nNOPQRSTUVWXYZ`nabcdefghijklm`nnopqrstuvwxyz`n0123456789 &?!£`$%@"
    $ui.FnSizes.Inlines.Clear()
    $sample = Get-Sample
    foreach ($sz in 12, 18, 24, 36, 54) {
        if ($ui.FnSizes.Inlines.Count) { $ui.FnSizes.Inlines.Add((New-Object Windows.Documents.LineBreak)) }
        $run = New-Object Windows.Documents.Run $sample
        $run.FontFamily = $Item.Family; $run.FontSize = $sz
        $run.FontWeight = $Item.Weight; $run.FontStyle = $Item.Style; $run.FontStretch = $Item.Stretch
        $ui.FnSizes.Inlines.Add($run)
    }
    $lines = @("Styles: $(if ($Item.Faces) { $Item.Faces } else { 'Regular' })")
    if ($Item.Glyphs) { $lines += "Characters: $($Item.Glyphs)" }
    foreach ($k in $Item.Info.Keys) { if ($Item.Info[$k]) { $lines += "$($k): $($Item.Info[$k])" } }
    if ($Item.File) { $lines += "File: $($Item.File)" }
    $ui.FnInfo.Text = $lines -join "`n"
}

function Get-Sample {
    $t = $script:UI.TxtSample.Text
    if (-not $t.Trim()) { return 'The quick brown fox jumps over the lazy dog' }
    return $t
}

function Update-Sample {
    <# The list draws its sample and size from the window's DataContext. #>
    $ui = $script:UI
    $script:Window.DataContext = [pscustomobject]@{ Sample = (Get-Sample); Size = [double]$ui.SldSize.Value }
    $ui.TxtSize.Text = [string][int]$ui.SldSize.Value
    $ui.TxtSampleHint.Visibility = if ($ui.TxtSample.Text) { 'Collapsed' } else { 'Visible' }
    Show-Font $ui.LstFonts.SelectedItem
}

function Update-Buttons {
    $ui = $script:UI
    $sel = @($ui.LstFonts.SelectedItems)
    $canInstall = @($sel | Where-Object { -not $_.Installed }).Count
    $canRemove = @($sel | Where-Object { $_.Installed -eq 'you' }).Count
    $ui.BtnInstall.IsEnabled = $canInstall -gt 0
    $ui.BtnInstall.Content = if ($canInstall -gt 1) { "Install $canInstall for me" } else { 'Install for me' }
    $ui.BtnRemove.IsEnabled = $canRemove -gt 0
    $ui.BtnRemove.Content = if ($canRemove -gt 1) { "Remove $canRemove" } else { 'Remove' }
    $ui.BtnRemove.ToolTip = if (@($sel | Where-Object { $_.Installed -eq 'everyone' }).Count) { 'Fonts installed for everyone need an administrator to remove: use Windows Settings, Fonts.' } else { 'Take the fonts you installed out of Windows (their files go to the Recycle Bin)' }
    $ui.BtnRemoveFolder.IsEnabled = [bool]($ui.LstSources.SelectedItem -and $ui.LstSources.SelectedItem.Path)
}

function Install-Selected {
    $ui = $script:UI
    $sel = @($ui.LstFonts.SelectedItems | Where-Object { -not $_.Installed })
    if (-not $sel.Count) { return }
    $notes = @(); $ok = 0
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        foreach ($f in $sel) {
            try { $n = Install-FontFile $f; if ($n) { $notes += $n } else { $ok++ } }
            catch { $notes += "$($f.Name): $($_.Exception.Message)" }
        }
        Send-FontChange
    } finally { $script:Window.Cursor = $null }
    Set-InstalledMarks $script:Fonts
    $ui.LstFonts.Items.Refresh()
    Show-Font $ui.LstFonts.SelectedItem
    Update-Buttons
    $msg = "Installed $ok font$(if ($ok -ne 1) { 's' }) for you. They're ready in your apps (one that's already open may need restarting)."
    if ($notes.Count) { [void](Show-AppMessage ($msg + "`n`n" + ($notes -join "`n"))) }
    Set-Status $msg $(if ($notes.Count) { 'Warn' } else { 'Good' })
}

function Remove-Selected {
    $ui = $script:UI
    $sel = @($ui.LstFonts.SelectedItems | Where-Object { $_.Installed -eq 'you' })
    if (-not $sel.Count) { return }
    $names = ($sel | Select-Object -First 8 | ForEach-Object { $_.Name }) -join "`n"
    if (-not (Show-AppMessage "Remove $($sel.Count) font$(if ($sel.Count -ne 1) { 's' }) installed for you?`n`n$names$(if ($sel.Count -gt 8) { "`n..." })`n`nTheir files go to the Recycle Bin. Documents that use them will show another font instead." 'Remove fonts' 'Remove' 'Cancel')) { return }
    $notes = @(); $ok = 0
    foreach ($f in $sel) {
        try { $n = Uninstall-FontFile $f; if ($n) { $notes += $n } else { $ok++ } }
        catch { $notes += "$($f.Name): $($_.Exception.Message)" }
    }
    Send-FontChange
    $src = $ui.LstSources.SelectedItem
    if ($src -and -not $src.Path) { Start-Reading $src }
    else { Set-InstalledMarks $script:Fonts; $ui.LstFonts.Items.Refresh(); Update-Buttons }
    $msg = "Removed $ok font$(if ($ok -ne 1) { 's' })."
    if ($notes.Count) { [void](Show-AppMessage ($msg + "`n`n" + ($notes -join "`n"))) }
    Set-Status $msg $(if ($notes.Count) { 'Warn' } else { 'Good' })
}

function Add-FontFolder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Pick a folder of fonts (folders inside it are read too)'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $p = $dlg.SelectedPath
    if (@($script:Settings.Folders) -notcontains $p) { $script:Settings.Folders = @($script:Settings.Folders) + $p; Save-AppSetting }
    Show-Sources $p
}

function Remove-FontFolder {
    $src = $script:UI.LstSources.SelectedItem
    if (-not $src -or -not $src.Path) { return }
    $script:Settings.Folders = @($script:Settings.Folders | Where-Object { $_ -ne $src.Path })
    Save-AppSetting
    Show-Sources
    Set-Status "Took $($src.Title) off the list. Nothing on the disk was touched."
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1280, $area.Width * 0.8))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(800, $area.Height * 0.85))
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'Font-Browser.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'SldSize', 'TxtSize', 'TxtSample', 'TxtSampleHint', 'BtnClearSample', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'Progress', 'BtnAddFolder', 'BtnRemoveFolder',
                   'LstSources', 'BtnInstall', 'BtnRemove', 'TxtFind', 'TxtFindHint', 'BtnClearFind', 'TxtCount', 'TxtEmpty', 'LstFonts', 'TxtPick', 'PanelFont', 'FnName', 'FnInstalled',
                   'FnAlpha', 'FnSizes', 'FnInfo', 'BtnShowFile', 'Busy', 'BusyText', 'BusyNote', 'BusyBar') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Font-Browser.png'
    $ui.SldSize.Value = [double]$script:Settings.Size

    $script:ReadTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ReadTimer.Interval = [TimeSpan]::FromMilliseconds(30)
    $script:ReadTimer.Add_Tick({ try { Step-Reading } catch { $script:ReadTimer.Stop(); Write-AppLog "Reading: $($_.Exception.Message)" } })

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $sampleTimer = New-Object Windows.Threading.DispatcherTimer
    $sampleTimer.Interval = [TimeSpan]::FromMilliseconds(200)
    $sampleTimer.Add_Tick({ $sampleTimer.Stop(); Update-Sample })
    $ui.TxtSample.Add_TextChanged({ $ui.TxtSampleHint.Visibility = if ($ui.TxtSample.Text) { 'Collapsed' } else { 'Visible' }; $sampleTimer.Stop(); $sampleTimer.Start() })
    $ui.BtnClearSample.Add_Click({ $ui.TxtSample.Text = ''; $ui.TxtSample.Focus() | Out-Null })
    $ui.SldSize.Add_ValueChanged({ if ($script:UI) { $ui.TxtSize.Text = [string][int]$ui.SldSize.Value; $sampleTimer.Stop(); $sampleTimer.Start() } })
    $findTimer = New-Object Windows.Threading.DispatcherTimer
    $findTimer.Interval = [TimeSpan]::FromMilliseconds(200)
    $findTimer.Add_Tick({ $findTimer.Stop(); Show-Fonts })
    $ui.TxtFind.Add_TextChanged({ $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $findTimer.Stop(); $findTimer.Start() })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Text = ''; $ui.TxtFind.Focus() | Out-Null })
    $ui.TxtFind.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $ui.TxtFind.Text) { $e.Handled = $true; $ui.TxtFind.Text = '' } })

    $ui.LstSources.Add_SelectionChanged({ Invoke-Safely { Start-Reading $ui.LstSources.SelectedItem; Update-Buttons } })
    $ui.LstFonts.Add_SelectionChanged({ Show-Font $ui.LstFonts.SelectedItem; Update-Buttons })
    $ui.BtnAddFolder.Add_Click({ Invoke-Safely { Add-FontFolder } })
    $ui.BtnRemoveFolder.Add_Click({ Invoke-Safely { Remove-FontFolder } })
    $ui.BtnInstall.Add_Click({ Invoke-Safely { Install-Selected } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Selected } })
    $ui.BtnShowFile.Add_Click({ $f = $ui.LstFonts.SelectedItem; if ($f) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$($f.File)`"" } })

    Import-FontCache
    $window.Add_ContentRendered({
        Update-Sample
        Show-Sources $(if (@($script:Settings.Folders).Count) { @($script:Settings.Folders)[0] } else { '' })
        Set-Status $(if (@($script:Settings.Folders).Count) { 'Pick a font to see it larger; type your own words at the top.' } else { 'Add a folder of fonts (Add folder... on the left), or look through the installed ones.' })
    })
    $window.Add_Closing({ $script:ReadTimer.Stop(); $script:Settings.Size = [int]$ui.SldSize.Value; Save-AppSetting })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
