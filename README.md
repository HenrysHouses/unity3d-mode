# unity3d-mode

An Emacs minor mode for working with Unity projects. It provides Unity project
commands, documentation and UnityCsReference search, and optional integrations
with Roslyn, Dape, and Evil.

## Doom Emacs installation

Add the package to Doom's `packages.el`:

```elisp
(package! unity3d
  :recipe (:host github :repo "HenrysHouses/unity3d-mode"))
```

Then run `doom sync` and add this to `config.el`:

```elisp
(use-package! unity3d)
```

The mode detects Unity project buffers automatically. Its default command
prefix is `C-c u`.

## Unity CLI

The editor commands use the `unity` executable by default. Install the Unity
CLI with the official installer:

**macOS / Linux**

```sh
curl -fsSL https://unity.com/install.sh | bash
```

**Windows (PowerShell)**

```powershell
irm https://unity.com/install.ps1 | iex
```

Open a new shell and verify it is available with `unity --version`. If Emacs
cannot find it, make sure the install location is on Emacs's `PATH`, or set
`unity3d-cli-executable` to its full path.

For Unity's complete install and update instructions, see the [official Unity
CLI guide](https://docs.unity.com/en-us/unity-cli/use-unity-cli#install-the-unity-cli).

## Roslyn language server (C# support)

The Roslyn LSP integration requires `lsp-mode`, a C# major mode
(`csharp-mode` or `csharp-ts-mode`), and the .NET SDK. Install the Roslyn
language server as a global .NET tool:

```sh
dotnet tool install --global roslyn-language-server --prerelease
```

See the [Roslyn language-server package page](https://www.nuget.org/packages/roslyn-language-server)
for its install command and requirements, and Microsoft's [.NET global tools
guide](https://learn.microsoft.com/en-us/dotnet/core/tools/global-tools) for
general tool installation details.

The tool installs a `roslyn-language-server` executable. Confirm it is on your
`PATH` with `dotnet tool list --global` and your shell's command lookup
(`command -v roslyn-language-server` on macOS/Linux, or
`Get-Command roslyn-language-server` in PowerShell). The global tool directory
is usually `~/.dotnet/tools` on macOS/Linux and
`%USERPROFILE%\.dotnet\tools` on Windows; add it to `PATH` if needed.

The package looks for `roslyn-language-server` on `PATH` when it loads. If
Emacs cannot find it, set its full path in Doom's `config.el`, for example:

```elisp
(after! unity3d
  (setq unity3d-roslyn-language-server
        "/absolute/path/to/roslyn-language-server"))
```

Roslyn starts automatically through `lsp-mode`; do not launch the server
manually. This installs the language server, not the optional
`Microsoft.Unity.Analyzers.dll` Unity analyzer. The package includes
`UnityAnalyzer.targets`, but not that analyzer DLL; configure
`unity3d-unity-analyzer-dll` if you have it, or set it to `nil` to disable the
analyzer integration. The official [Microsoft.Unity.Analyzers project
README](https://github.com/microsoft/Microsoft.Unity.Analyzers) describes its
supported integrations; its [NuGet package page](https://www.nuget.org/packages/Microsoft.Unity.Analyzers)
has installation instructions for package-based use. If you only need the
analyzer DLL, download the `.nupkg` and extract it like a ZIP archive; the DLL
is at `analyzers/dotnet/cs/Microsoft.Unity.Analyzers.dll`. Point
`unity3d-unity-analyzer-dll` at the extracted file.

## Unity debugging with DotRush

The package does not download DotRush. Download the
[`DotRush.Bundle.DebuggerMono.zip` bundle from the latest DotRush release](https://github.com/JaneySprings/DotRush/releases/latest/download/DotRush.Bundle.DebuggerMono.zip)
and extract **all** its files together into:

```text
<doom-emacs-dir>/debug-adapters/dotrush/
```

The expected file is
`<doom-emacs-dir>/debug-adapters/dotrush/monodbg.dll`. Keep the other DLLs from
the archive beside it; the debugger may need them. The default path is based on
Doom's `doom-emacs-dir` (or `user-emacs-directory` outside Doom). If you extract
the bundle elsewhere, set `unity3d-dape-monodbg-path` to the full path of
`monodbg.dll`. Debugging also requires the `dape` package to be enabled and the `dotnet` executable on
`PATH`.

## Optional integrations

When Yasnippet is available, the package loads its bundled snippets and activates
the `unity3d-mode` snippet category only in Unity project buffers. Generic C#
templates are grouped under `C#`, with Unity-specific templates under `C# > Unity`.

Evil Ex commands are registered if Evil is loaded. Roslyn and Dape integrations
are set up when `lsp-mode` and `dape` are loaded, respectively. Unity CLI,
Roslyn, and DotRush features require their external tools as described above.

When `quickfixlist-mode` is installed, `C-c u l` opens diagnostics from the
current LSP workspace in its quickfix list. A sibling `../quickfixlist-mode`
checkout is discovered automatically; otherwise, add that package to Emacs's
`load-path`. `C-c u D` remains the Roslyn diagnostics refresh command.
