;;; unity3d.el --- minor mode for Unity3D Projects -*- Mode: Emacs-Lisp; lexical-binding: t -*-

(require 'cl-lib)
(require 'browse-url)
(require 'dired-aux)
(require 'eww)
(require 'seq)
(require 'subr-x)
(require 'url)

(defvar dape-configs)
(defvar doom-emacs-dir)
(defvar lsp--buffer-workspaces)
(defvar lsp--cur-workspace)
(defvar lsp--semantic-tokens-cache)
(defvar lsp-progress-function)

(declare-function evil-ex-define-cmd "evil-ex" (cmd function))
(declare-function lsp--client-server-id "lsp-mode" (client))
(declare-function lsp--info "lsp-mode" (format-string &rest args))
(declare-function lsp--semantic-tokens-putcache "lsp-semantic-tokens" (&rest args))
(declare-function lsp--semantic-tokens-request "lsp-semantic-tokens" (region &optional no-check))
(declare-function lsp--uri-to-path "lsp-mode" (uri))
(declare-function lsp--window-log-message "lsp-mode" (workspace params))
(declare-function lsp--window-show-message "lsp-mode" (workspace params))
(declare-function lsp--workspace-client "lsp-mode" (workspace))
(declare-function lsp--workspace-diagnostics "lsp-mode" (workspace))
(declare-function lsp--workspace-buffers "lsp-mode" (workspace))
(declare-function lsp--workspace-print "lsp-mode" (workspace))
(declare-function lsp--workspace-server-capabilities "lsp-mode" (workspace))
(declare-function lsp-activate-on "lsp-mode" (&rest languages))
(declare-function lsp-diagnostics--apply-pull-diagnostics "lsp-diagnostics" (workspace path kind items))
(declare-function lsp-diagnostics--request-pull-diagnostics "lsp-mode" (workspace))
(declare-function lsp-get "lsp-protocol" (from key))
(declare-function lsp-register-client "lsp-mode" (client))
(declare-function lsp-register-custom-settings "lsp-mode" (settings))
(declare-function lsp-request-async "lsp-mode" (method params callback &rest args))
(declare-function lsp-stdio-connection "lsp-mode" (command &optional test-command))
(declare-function lsp-workspaces "lsp-mode" ())
(declare-function make-lsp-client "lsp-mode" (&rest args))
(declare-function quickfixlist-lsp-diagnostics "quickfixlist-mode"
  (&optional all-workspaces))
(declare-function yas-activate-extra-mode "yasnippet" (mode))
(declare-function yas-reload-all "yasnippet" (&optional no-jit interactive))

(defun unity3d--home-dir ()
  "Return the user's home directory from $HOME."
  (file-name-as-directory (or (getenv "HOME") (expand-file-name "~"))))

(defconst unity3d--package-dir
  (file-name-directory
   (or load-file-name buffer-file-name (locate-library "unity3d") default-directory))
  "Directory from which `unity3d' was loaded.")

(defconst unity3d--snippets-dir
  (expand-file-name "snippets" unity3d--package-dir)
  "Directory containing snippets bundled with `unity3d'.")

(defun unity3d--default-analyzer-targets ()
  "Locate the bundled UnityAnalyzer.targets file, if present."
  (let* ((local-targets (expand-file-name "UnityAnalyzer.targets" unity3d--package-dir))
         (true-dir (file-name-directory
                    (file-truename
                     (or load-file-name buffer-file-name (locate-library "unity3d") default-directory))))
         (true-targets (expand-file-name "UnityAnalyzer.targets" true-dir)))
    (cond
     ((file-exists-p local-targets) local-targets)
     ((file-exists-p true-targets) true-targets)
     (t nil))))

(defgroup unity3d nil
  "Minor mode for working in Unity3D projects."
  :group 'tools)

(defcustom unity3d-current-project nil
  "Optional name of your active unity3d project under `unity3d-project-root'.
When nil, Unity projects are discovered as direct subdirectories of
`unity3d-project-root' containing ProjectSettings/ProjectVersion.txt."
  :type '(choice (const :tag "Auto-detect in project root" nil)
                 string)
  :group 'unity3d)

(defcustom unity3d-project-root
  (file-name-as-directory (expand-file-name "repos" (unity3d--home-dir)))
  "Root folder containing Unity project repositories (e.g. ~/repos/myproj)."
  :type 'directory
  :group 'unity3d)

(defcustom unity3d-documentation-folder
  (file-name-as-directory (expand-file-name "Documents/unity" (unity3d--home-dir)))
  "Root folder containing versioned Unity3D local documentation directories."
  :type 'directory
  :group 'unity3d)

(defcustom unity3d-cs-reference-folder
  (file-name-as-directory (expand-file-name "repos/UnityCSReference" (unity3d--home-dir)))
  "Local directory where UnityCsReference is cloned."
  :type 'directory
  :group 'unity3d)

(defcustom unity3d-cs-reference-repo-url
  "https://github.com/Unity-Technologies/UnityCsReference.git"
  "Git remote URL for UnityCsReference."
  :type 'string
  :group 'unity3d)

(defcustom unity3d-doc-display 'eww
  "How Unity documentation HTML files are displayed."
  :type '(choice (const :tag "Render in Emacs with EWW" eww)
                 (const :tag "Open in system browser" browser))
  :group 'unity3d)

(defcustom unity3d-command-prefix (kbd "C-c u")
  "Key sequence prefix for Unity3D commands.
Documentation and UnityCsReference commands are bound beneath this prefix."
  :type 'key-sequence
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'unity3d--refresh-mode-map)
           (unity3d--refresh-mode-map)))
  :group 'unity3d)

(defcustom unity3d-find-doc-key (kbd "d")
  "Key sequence for documentation search, relative to `unity3d-command-prefix'."
  :type 'key-sequence
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'unity3d--refresh-mode-map)
           (unity3d--refresh-mode-map)))
  :group 'unity3d)

(defcustom unity3d-find-cs-reference-key (kbd "c")
  "Key sequence for UnityCsReference search, relative to `unity3d-command-prefix'."
  :type 'key-sequence
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'unity3d--refresh-mode-map)
           (unity3d--refresh-mode-map)))
  :group 'unity3d)

(defcustom unity3d-auto-enable t
  "When non-nil, automatically enable `unity3d-mode' in Unity project buffers."
  :type 'boolean
  :group 'unity3d)

(defcustom unity3d-cli-executable "unity"
  "Executable name or path for the Unity CLI."
  :type 'string
  :group 'unity3d)

(defcustom unity3d-enable-evil-ex-commands t
  "When non-nil, register `:wr' and `:war' Evil Ex commands when Evil loads."
  :type 'boolean
  :group 'unity3d)

(defcustom unity3d-enable-roslyn-lsp t
  "When non-nil, register the `roslyn-unity' LSP client and workspace helpers."
  :type 'boolean
  :group 'unity3d)

(defcustom unity3d-roslyn-language-server
  (or (executable-find "roslyn-language-server")
      (let ((mason (expand-file-name ".local/share/nvim/mason/bin/roslyn-language-server"
                                     (unity3d--home-dir))))
        (and (file-executable-p mason) mason)))
  "Path to the Roslyn language server executable for Unity C# projects."
  :type '(choice (const :tag "Disabled" nil)
                 file)
  :group 'unity3d)

(defcustom unity3d-unity-analyzer-targets
  (unity3d--default-analyzer-targets)
  "Path to the MSBuild targets file that injects Microsoft.Unity.Analyzers."
  :type '(choice (const :tag "Disabled" nil)
                 file)
  :group 'unity3d)

(defcustom unity3d-unity-analyzer-dll
  (expand-file-name "Development/analyzers/dotnet/cs/Microsoft.Unity.Analyzers.dll"
                    (unity3d--home-dir))
  "Path to Microsoft.Unity.Analyzers.dll passed via `UNITY_ANALYZER_DLL'."
  :type '(choice (const :tag "Disabled" nil)
                 file)
  :group 'unity3d)

(defcustom unity3d-roslyn-workspace-refresh-min-interval 15.0
  "Minimum seconds between automatic full-workspace Roslyn diagnostic pulls."
  :type 'number
  :group 'unity3d)

(defcustom unity3d-enable-dape t
  "When non-nil, register the `unity' debug configuration with `dape'."
  :type 'boolean
  :group 'unity3d)

(defcustom unity3d-dape-monodbg-path
  (expand-file-name "debug-adapters/dotrush/monodbg.dll"
                    (if (boundp 'doom-emacs-dir)
                        doom-emacs-dir
                      user-emacs-directory))
  "Path to DotRush's `monodbg.dll' Unity debug adapter."
  :type '(choice (const :tag "Disabled" nil)
                 file)
  :group 'unity3d)

(defvar unity3d-rgrep-unity3d-extensions "*.cs")

(defun unity3d--unity-project-root-p (dir)
  "Return non-nil if DIR is a Unity project root."
  (and dir
       (file-directory-p dir)
       (file-directory-p (expand-file-name "Assets" dir))
       (file-exists-p
        (expand-file-name "ProjectSettings/ProjectVersion.txt" dir))))

(defun unity3d-project-p (&optional dir)
  "Return non-nil if DIR or the current buffer belongs to a Unity project."
  (let ((default-directory (or dir default-directory)))
    (and (unity3d--emacs-project-root) t)))

(defun unity3d--emacs-project-root ()
  "Return the active Emacs project root if it is a Unity project, else nil.
Checks `project-current', `projectile-project-root' (if available), and any
enclosing directory above `default-directory' containing
ProjectSettings/ProjectVersion.txt."
  (unless (and default-directory (file-remote-p default-directory))
    (let ((proj-root
           (when (fboundp 'project-current)
             (let ((proj (ignore-errors (project-current nil))))
               (when proj
                 (if (fboundp 'project-root)
                     (project-root proj)
                   (car (with-no-warnings (project-roots proj))))))))
          (projectile-root
           (when (fboundp 'projectile-project-root)
             (ignore-errors (projectile-project-root))))
          (dominating
           (locate-dominating-file
            default-directory #'unity3d--unity-project-root-p)))
      (cond
       ((unity3d--unity-project-root-p proj-root)
        (file-name-as-directory (expand-file-name proj-root)))
       ((unity3d--unity-project-root-p projectile-root)
        (file-name-as-directory (expand-file-name projectile-root)))
       (dominating
        (file-name-as-directory (expand-file-name dominating)))
       (t nil)))))

(defun unity3d--set-current-project (project-dir)
  "Populate `unity3d-current-project' from PROJECT-DIR and return PROJECT-DIR."
  (when project-dir
    (let* ((dir (file-name-as-directory (expand-file-name project-dir)))
           (root (file-name-as-directory (expand-file-name unity3d-project-root)))
           (trimmed (directory-file-name dir))
           (parent (file-name-directory trimmed)))
      (setq unity3d-current-project
            (if (and parent (string= (file-name-as-directory parent) root))
                (file-name-nondirectory trimmed)
              trimmed))
      dir)))

(defvar unity3d--last-checked-dir nil
  "Last `default-directory' checked by `unity3d--on-buffer-change'.")

(defun unity3d--inside-reference-dir-p (dir)
  "Return non-nil if DIR is inside documentation or UnityCsReference folders."
  (when dir
    (let ((expanded (file-name-as-directory (expand-file-name dir))))
      (or (ignore-errors (file-in-directory-p expanded unity3d-documentation-folder))
          (ignore-errors (file-in-directory-p expanded unity3d-cs-reference-folder))))))

(defun unity3d-detect-current-project ()
  "Check if the active Emacs project is a Unity project.
Populates `unity3d-current-project' if found, or sets it to nil otherwise.
Preserves `unity3d-current-project' when viewing files inside
`unity3d-documentation-folder' or `unity3d-cs-reference-folder'."
  (interactive)
  (unless (unity3d--inside-reference-dir-p default-directory)
    (setq unity3d--last-checked-dir default-directory)
    (let ((root (unity3d--emacs-project-root)))
      (if root
          (unity3d--set-current-project root)
        (setq unity3d-current-project nil)))))

(defun unity3d--on-buffer-change (&rest _args)
  "Re-detect `unity3d-current-project' when switching to a different directory."
  (let ((buf (window-buffer (selected-window))))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (when (and default-directory
                   (not (minibufferp buf))
                   (not (string-prefix-p " " (buffer-name buf)))
                   (not (equal default-directory unity3d--last-checked-dir)))
          (unity3d-detect-current-project))))))

(defun unity3d-list-projects-in-root ()
  "Return direct subdirectories of `unity3d-project-root' that are Unity projects.
Checks only 1 level deep for ProjectSettings/ProjectVersion.txt."
  (when (file-directory-p unity3d-project-root)
    (let (projects)
      (dolist (entry (directory-files-and-attributes unity3d-project-root t nil t))
        (let* ((path (car entry))
               (name (file-name-nondirectory path))
               (dirp (eq t (car (cdr entry)))))
          (when (and dirp
                     (not (member name '("." "..")))
                     (unity3d--unity-project-root-p path))
            (push (file-name-as-directory path) projects))))
      (sort projects #'string<))))

(defun unity3d-current-project-dir (&optional prompt)
  "Return the root directory of the active Unity project, or nil if not found.
Checks in order:
1. Opened Emacs project root (or enclosing directory above `default-directory')
   if it contains ProjectSettings/ProjectVersion.txt, populating
   `unity3d-current-project'.
2. `unity3d-current-project' under `unity3d-project-root', if set.
3. Direct subdirectories (depth 1) of `unity3d-project-root' containing
   ProjectSettings/ProjectVersion.txt, populating `unity3d-current-project'.
   When multiple projects exist and PROMPT is non-nil, prompt to select one."
  (let* ((emacs-project (unity3d--emacs-project-root))
         (configured (and unity3d-current-project
                          (not (string-empty-p unity3d-current-project))
                          (expand-file-name unity3d-current-project unity3d-project-root))))
    (cond
     (emacs-project
      (unity3d--set-current-project emacs-project))
     ((and configured (unity3d--unity-project-root-p configured))
      (file-name-as-directory configured))
     (t
      (let ((projects (unity3d-list-projects-in-root)))
        (cond
         ((null projects) nil)
         ((= (length projects) 1)
          (unity3d--set-current-project (car projects)))
         (prompt
          (let* ((names (mapcar (lambda (p) (file-name-nondirectory (directory-file-name p)))
                                projects))
                 (choice (completing-read "Unity project: " names nil t)))
            (unity3d--set-current-project
             (expand-file-name choice unity3d-project-root))))
         (t (unity3d--set-current-project (car projects)))))))))

(defun unity3d-current-assets-dir ()
  "Return the Assets directory of the active Unity project, or nil."
  (let ((project-dir (unity3d-current-project-dir)))
    (when project-dir
      (file-name-as-directory (expand-file-name "Assets" project-dir)))))

(defun unity3d-project-unity-version (&optional project-dir)
  "Read the Unity editor version from PROJECT-DIR's ProjectVersion.txt.
Returns nil if the version file is missing or cannot be parsed."
  (let* ((root (or project-dir (unity3d-current-project-dir)))
         (version-file (and root (expand-file-name "ProjectSettings/ProjectVersion.txt" root))))
    (when (and version-file (file-readable-p version-file))
      (with-temp-buffer
        (insert-file-contents version-file)
        (when (re-search-forward "^m_EditorVersion:[ \t]*\\([^ \t\r\n]+\\)" nil t)
          (match-string 1))))))

(defun unity3d-major-minor-version (version)
  "Extract the MAJOR.MINOR stream from Unity VERSION string."
  (if (string-match "^\\([0-9]+\\.[0-9]+\\)" version)
      (match-string 1 version)
    version))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; unity3d searching

(defun unity3d-current-word-or-region ()
  "Return the active region text or the word at point."
  (if (use-region-p)
      (buffer-substring-no-properties (region-beginning) (region-end))
    (or (current-word t t) "")))

;; (defun unity3d-rgrep-fast (searched-str)
;;   (concat "rgrep symbol in " unity3d-current-project)
;;   (interactive (list (let* ((word (unity3d-current-word-or-region))
;; (input (read-string (concat "Search " unity3d-current-project "(default: \"" word "\"): ") nil 'unity3d-grep-history)))
;; (if (string= input "") word input))))
;;   (grep-compute-defaults)
;;   (rgrep searched-str unity3d-rgrep-unity3d-extensions (unity3d-current-assets-dir))
;;   (select-window (next-window))
;;   (delete-other-windows)
;;   (sleep-for 1.0)
;;   (search-forward "/dev/null")
;;   (next-line)
;;   (beginning-of-line))

;; (defun unity3d-rgrep (searched-str path)
;;   "rgrep symbol in Engine codebase."
;;   (interactive (list (let* ((word (unity3d-current-word-or-region))
;; (input (read-string (concat "Search for (default: \"" word "\"): ") nil 'unity3d-grep-history))) 
;; (if (string= input "") word input))
;; (let* ((default-path (expand-file-name "Engine" (unity3d-current-assets-dir)))
;; (input (read-directory-name (concat "Module Folder (default Engine)") default-path)))
;; (if (string= input "") default-path input))))
;;   (grep-compute-defaults)
;;   (rgrep searched-str unity3d-rgrep-unity3d-extensions path)
;;   (select-window (next-window))
;;   (delete-other-windows)
;;   )

(defun unity3d-find-name-dired (pattern &optional dir)
  "Wrapper over `find-name-dired' that takes the word at point as default."
  (interactive
   (let* ((default-dir (or (unity3d-current-assets-dir) unity3d-project-root))
          (pattern (read-string "Pattern: "
                                (concat "*" (unity3d-current-word-or-region) "*")
                                'unity3d-find-name-dired-history))
          (dir (read-directory-name "Path: " default-dir)))
     (list pattern dir)))
  (let ((fixed-dir (or dir (unity3d-current-assets-dir) unity3d-project-root)))
    (find-name-dired fixed-dir pattern)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; unity3d documentation & UnityCsReference provisioning

(defun unity3d--dir-non-empty-p (dir)
  "Return non-nil if DIR exists and contains entries other than . and .."
  (and (file-directory-p dir)
       (cl-some (lambda (name) (not (member name '("." ".."))))
                (directory-files dir))))

(defun unity3d--collect-files (dir regexp)
  "Recursively collect files under DIR whose basename matches REGEXP.
Skips .git directories and matches case-insensitively."
  (let ((case-fold-search t)
        (results nil)
        (stack (list (directory-file-name (expand-file-name dir)))))
    (while stack
      (let ((current (pop stack)))
        (dolist (entry (directory-files-and-attributes current t nil t))
          (let* ((path (car entry))
                 (attrs (cdr entry))
                 (name (file-name-nondirectory path))
                 (dirp (eq t (car attrs))))
            (cond
             ((member name '("." ".." ".git")) nil)
             (dirp (push path stack))
             ((string-match-p regexp name) (push path results)))))))
    (sort results #'string<)))

(defun unity3d--download-file (url dest)
  "Download URL to DEST, returning non-nil on success."
  (condition-case nil
      (if (executable-find "curl")
          (zerop (call-process "curl" nil nil nil "-fsSL" "-o" dest url))
        (url-copy-file url dest t)
        (and (file-exists-p dest)
             (> (or (nth 7 (file-attributes dest)) 0) 0)))
    (error nil)))

(defun unity3d--extract-zip (zip-file target-dir)
  "Extract ZIP-FILE into TARGET-DIR."
  (make-directory target-dir t)
  (with-temp-buffer
    (let ((exit-code
           (cond
            ((executable-find "unzip")
             (call-process "unzip" nil (current-buffer) nil
                           "-q" "-o" zip-file "-d" target-dir))
            ((executable-find "tar")
             (call-process "tar" nil (current-buffer) nil
                           "-xf" zip-file "-C" target-dir))
            ((executable-find "powershell")
             (call-process "powershell" nil (current-buffer) nil
                           "-NoProfile" "-Command"
                           (format "Expand-Archive -LiteralPath '%s' -DestinationPath '%s' -Force"
                                   (replace-regexp-in-string "'" "''" zip-file)
                                   (replace-regexp-in-string "'" "''" target-dir))))
            (t
             (user-error "No zip extraction tool found (need unzip, tar, or powershell)")))))
      (unless (zerop exit-code)
        (error "Failed to extract %s (exit %d): %s"
               zip-file exit-code (string-trim (buffer-string)))))))

(defun unity3d-find-version-doc-dir (version)
  "Return the local documentation directory matching Unity VERSION, or nil."
  (when version
    (let* ((major-minor (unity3d-major-minor-version version))
           (candidates (delete-dups
                        (list (expand-file-name version unity3d-documentation-folder)
                              (expand-file-name major-minor unity3d-documentation-folder)))))
      (cl-loop for dir in candidates
               when (unity3d--dir-non-empty-p dir)
               return (file-name-as-directory dir)))))

(defun unity3d-download-documentation (version target-dir)
  "Download and extract offline Unity documentation for VERSION into TARGET-DIR."
  (let* ((doc-version (unity3d-major-minor-version version))
         (urls (list (format "https://cloudmedia-docs.unity3d.com/docscloudstorage/en/%s/UnityDocumentation.zip"
                             doc-version)
                     (format "https://storage.googleapis.com/docscloudstorage/%s/UnityDocumentation.zip"
                             doc-version)))
         (tmp-zip (make-temp-file "unity3d-docs-" nil ".zip"))
         (downloaded nil))
    (unwind-protect
        (progn
          (message "Downloading Unity %s documentation..." doc-version)
          (setq downloaded
                (cl-loop for url in urls
                         thereis (unity3d--download-file url tmp-zip)))
          (unless downloaded
            (user-error "Failed to download Unity %s documentation" doc-version))
          (message "Extracting Unity %s documentation to %s..." doc-version target-dir)
          (unity3d--extract-zip tmp-zip target-dir)
          (message "Unity %s documentation ready at %s" doc-version target-dir)
          (file-name-as-directory target-dir))
      (when (file-exists-p tmp-zip)
        (delete-file tmp-zip)))))

(defun unity3d-ensure-documentation ()
  "Return the local documentation directory matching the current Unity project.
If a project is found with a Unity version but no local documentation exists,
prompt the user to download and extract it under `unity3d-documentation-folder'."
  (let ((project-dir (unity3d-current-project-dir t)))
    (if project-dir
        (let ((version (unity3d-project-unity-version project-dir)))
          (unless version
            (user-error "Found Unity project at %s, but could not read version from ProjectSettings/ProjectVersion.txt"
                        project-dir))
          (or (unity3d-find-version-doc-dir version)
              (let* ((doc-version (unity3d-major-minor-version version))
                     (target-dir (file-name-as-directory
                                  (expand-file-name doc-version unity3d-documentation-folder))))
                (if (y-or-n-p
                     (format "Unity %s project found, but no local documentation exists. Download and extract to %s? "
                             version target-dir))
                    (unity3d-download-documentation version target-dir)
                  (user-error "Local documentation for Unity %s is not available" version)))))
      (if (unity3d--dir-non-empty-p unity3d-documentation-folder)
          unity3d-documentation-folder
        (user-error "No Unity project or local documentation found")))))

(defun unity3d--git-output (repo-dir &rest args)
  "Run git in REPO-DIR with ARGS and return trimmed stdout on success, or nil."
  (with-temp-buffer
    (let ((exit-code (apply #'call-process "git" nil (current-buffer) nil
                            (if repo-dir (append (list "-C" repo-dir) args) args))))
      (when (zerop exit-code)
        (string-trim (buffer-string))))))

(defun unity3d--cs-ref-resolve-remote-ref (version)
  "Resolve VERSION to a remote ref pair (tag . REF) or (branch . REF), or nil."
  (when version
    (let ((major-minor (unity3d-major-minor-version version)))
      (cond
       ((unity3d--git-output nil "ls-remote" "--exit-code" "--tags"
                             unity3d-cs-reference-repo-url
                             (concat "refs/tags/" version))
        (cons 'tag version))
       ((unity3d--git-output nil "ls-remote" "--exit-code" "--heads"
                             unity3d-cs-reference-repo-url
                             (concat "refs/heads/" major-minor))
        (cons 'branch major-minor))
       (t nil)))))

(defun unity3d--git-current-ref (repo-dir)
  "Return the current tag or branch name checked out in REPO-DIR."
  (or (unity3d--git-output repo-dir "describe" "--tags" "--exact-match" "HEAD")
      (let ((branch (unity3d--git-output repo-dir "symbolic-ref" "--short" "HEAD")))
        (unless (string-empty-p (or branch "")) branch))
      (unity3d--git-output repo-dir "rev-parse" "--short" "HEAD")))

(defun unity3d--run-git-checked (repo-dir &rest args)
  "Run git with ARGS (optionally in REPO-DIR), signaling an error on failure."
  (with-temp-buffer
    (let ((exit-code (apply #'call-process "git" nil (current-buffer) nil
                            (if repo-dir (append (list "-C" repo-dir) args) args))))
      (unless (zerop exit-code)
        (error "git %s failed (exit %d): %s"
               (mapconcat #'identity args " ")
               exit-code
               (string-trim (buffer-string)))))))

(defun unity3d-ensure-cs-reference ()
  "Ensure UnityCsReference is cloned for the current project's target version.
Prompts to clone into `unity3d-cs-reference-folder' if missing, or to switch
to the matching tag/branch if an existing clone targets another version."
  (unless (executable-find "git")
    (user-error "git executable not found"))
  (let* ((project-dir (unity3d-current-project-dir t))
         (version (and project-dir (unity3d-project-unity-version project-dir)))
         (major-minor (and version (unity3d-major-minor-version version)))
         (repo-dir (directory-file-name (expand-file-name unity3d-cs-reference-folder)))
         (git-dir (expand-file-name ".git" repo-dir)))
    (if (not (file-directory-p git-dir))
        (progn
          (unless (y-or-n-p
                   (format "UnityCsReference not found. Clone%s into %s? "
                           (if version (format " Unity %s" version) "")
                           repo-dir))
            (user-error "UnityCsReference is not available at %s" repo-dir))
          (make-directory (file-name-directory repo-dir) t)
          (let ((ref-info (unity3d--cs-ref-resolve-remote-ref version)))
            (message "Cloning UnityCsReference%s into %s..."
                     (if ref-info (format " (%s)" (cdr ref-info)) "")
                     repo-dir)
            (if ref-info
                (unity3d--run-git-checked nil "clone" "--depth" "1"
                                          "--branch" (cdr ref-info)
                                          unity3d-cs-reference-repo-url repo-dir)
              (when version
                (message "Version %s not found in UnityCsReference; cloning default branch" version))
              (unity3d--run-git-checked nil "clone" "--depth" "1"
                                        unity3d-cs-reference-repo-url repo-dir))))
      (when version
        (let ((current-ref (unity3d--git-current-ref repo-dir)))
          (unless (and current-ref (member current-ref (list version major-minor)))
            (when (y-or-n-p
                   (format "UnityCsReference is on '%s', but project targets Unity %s. Switch to %s? "
                           (or current-ref "detached HEAD") version version))
              (let ((ref-info (unity3d--cs-ref-resolve-remote-ref version)))
                (cond
                 ((eq (car ref-info) 'tag)
                  (unity3d--run-git-checked repo-dir "fetch" "--depth" "1" "origin"
                                            (concat "refs/tags/" (cdr ref-info)
                                                    ":refs/tags/" (cdr ref-info)))
                  (unity3d--run-git-checked repo-dir "checkout" (cdr ref-info)))
                 ((eq (car ref-info) 'branch)
                  (unity3d--run-git-checked repo-dir "fetch" "--depth" "1" "origin"
                                            (concat "refs/heads/" (cdr ref-info)
                                                    ":refs/remotes/origin/" (cdr ref-info)))
                  (unity3d--run-git-checked repo-dir "checkout" "-B" (cdr ref-info)
                                            (concat "origin/" (cdr ref-info))))
                 (t
                  (message "Could not find tag %s or branch %s in UnityCsReference remote"
                           version major-minor)))))))))
    (file-name-as-directory repo-dir)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; unity3d utils

(defun unity3d--open-doc-file (file)
  "Display documentation HTML FILE according to `unity3d-doc-display'."
  (pcase unity3d-doc-display
    ('eww (eww-open-file file))
    ('browser (browse-url-of-file file))
    (_ (user-error "Unknown Unity documentation display option: %S"
                   unity3d-doc-display))))

(defun unity3d--find-and-open (root pattern exact-regexp fallback-regexp wildcard-ext open-fn label)
  "Search ROOT for files matching PATTERN and open with OPEN-FN.
When PATTERN contains wildcard characters (* or ?), WILDCARD-EXT is appended
if needed and converted to a regexp. Otherwise EXACT-REGEXP is tried first,
falling back to FALLBACK-REGEXP. Opens a single match via OPEN-FN or displays
multiple matches in Dired."
  (when (string-empty-p pattern)
    (user-error "Search pattern cannot be empty"))
  (let* ((wildcard-p (string-match-p "[*?]" pattern))
         (matches
          (if wildcard-p
              (let ((glob (if (string-suffix-p wildcard-ext pattern t)
                              pattern
                            (concat pattern wildcard-ext))))
                (unity3d--collect-files root (wildcard-to-regexp glob)))
            (or (and exact-regexp (unity3d--collect-files root exact-regexp))
                (unity3d--collect-files root fallback-regexp)))))
    (cond
     ((null matches)
      (message "No %s found matching '%s' in %s" label pattern root))
     ((= (length matches) 1)
      (funcall open-fn (car matches)))
     (t
      (dired (cons root (mapcar (lambda (f) (file-relative-name f root)) matches)))))))

(defun unity3d-find-doc (pattern)
  "Search local Unity documentation matching the active project's version.
Opens a single matching HTML page in Emacs, or lists matches in Dired."
  (interactive
   (let* ((word (unity3d-current-word-or-region))
          (input (read-string "Search doc: " word 'unity3d-find-doc-history)))
     (list (if (string= input "") word input))))
  (let* ((doc-dir (unity3d-ensure-documentation))
         (quoted (regexp-quote pattern)))
    (unity3d--find-and-open
     doc-dir pattern
     (concat "^" quoted "\\.html\\'")
     (concat ".*" quoted ".*\\.html\\'")
     ".html"
     #'unity3d--open-doc-file
     "Unity documentation")))

(defun unity3d-find-cs-reference (pattern)
  "Search UnityCsReference for C# files matching PATTERN.
Clones or switches ~/repos/UnityCSReference to the current project's target
Unity version when needed. Opens a single match in Emacs, or lists matches
in Dired."
  (interactive
   (let* ((word (unity3d-current-word-or-region))
          (input (read-string "Search UnityCsReference: " word 'unity3d-find-cs-reference-history)))
     (list (if (string= input "") word input))))
  (let* ((cs-dir (unity3d-ensure-cs-reference))
         (quoted (regexp-quote pattern)))
    (unity3d--find-and-open
     cs-dir pattern
     (concat "^" quoted "\\(?:\\.bindings\\)?\\.cs\\'")
     (concat ".*" quoted ".*\\.cs\\'")
     ".cs"
     #'find-file
     "UnityCsReference files")))

(defun unity3d-search-doc (pattern)
  "Search local Unity documentation for PATTERN."
  (interactive
   (let* ((word (unity3d-current-word-or-region))
          (input (read-string "Search doc: " word 'unity3d-find-doc-history)))
     (list (if (string= input "") word input))))
  (unity3d-find-doc pattern))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; unity3d CLI & editor control

(defun unity3d-cli-command (&rest args)
  "Run `unity3d-cli-executable' with ARGS in the active Unity project root.
Output is sent to the echo area / `*Messages*' without opening a buffer pane."
  (let ((root (unity3d--emacs-project-root)))
    (unless root
      (user-error "Only available in a Unity project"))
    (unless (executable-find unity3d-cli-executable)
      (user-error "Unity CLI executable not found: %s" unity3d-cli-executable))
    (let* ((trimmed-root (directory-file-name (expand-file-name root)))
           (default-directory (file-name-as-directory trimmed-root))
           (process-environment (cons (concat "UNITY_PROJECT_PATH=" trimmed-root)
                                      process-environment)))
      (with-temp-buffer
        (let* ((exit-code (apply #'call-process unity3d-cli-executable nil t nil args))
               (output (string-trim (buffer-string))))
          (if (zerop exit-code)
              (message "%s" (if (string-empty-p output)
                                "Unity CLI command succeeded"
                              output))
            (user-error "Unity CLI failed: %s"
                        (if (string-empty-p output)
                            (format "exit %d" exit-code)
                          output))))))))

;;;###autoload
(defun unity3d-recompile ()
  "Trigger script recompilation in the active Unity project."
  (interactive)
  (unity3d-cli-command "recompile"))

;;;###autoload
(defun unity3d-check-script-errors ()
  "Fetch recent error logs from the Unity console to the echo area."
  (interactive)
  (unity3d-cli-command "--format" "json" "command" "console get" "--tail" "100" "--level" "error"))

;;;###autoload
(defun unity3d-toggle-play ()
  "Toggle Unity Editor play mode."
  (interactive)
  (unity3d-cli-command
   "command" "script eval" "--code"
   "return UnityEditor.EditorApplication.isPlaying = !UnityEditor.EditorApplication.isPlaying;"))

;;;###autoload
(defun unity3d-toggle-pause ()
  "Toggle Unity Editor play mode pause."
  (interactive)
  (unity3d-cli-command "command" "editor.playmode pause"))

(defvar unity3d--play-watch-timer nil
  "Timer polling Unity Play mode state for focus restoration.")

(defvar unity3d--play-watch-process nil
  "Active async process checking Unity Play mode state.")

(defvar unity3d--play-watch-saw-playing nil
  "Non-nil once Play mode has been observed as active.")

(defvar unity3d--play-watch-start-time nil
  "Timestamp when `unity3d-play-and-focus' started watching Play mode.")

(defvar unity3d--play-watch-last-error nil
  "Most recent transient error reported by the Play mode watcher.")

(defun unity3d--stop-play-watch ()
  "Cancel any active Unity Play mode focus watcher."
  (when (timerp unity3d--play-watch-timer)
    (cancel-timer unity3d--play-watch-timer))
  (setq unity3d--play-watch-timer nil)
  (when (process-live-p unity3d--play-watch-process)
    (delete-process unity3d--play-watch-process))
  (setq unity3d--play-watch-process nil
        unity3d--play-watch-saw-playing nil
        unity3d--play-watch-start-time nil
        unity3d--play-watch-last-error nil))

(defun unity3d--hyprland-p ()
  "Return non-nil if the active window manager is Hyprland."
  (and (executable-find "hyprctl")
       (let ((sig (getenv "HYPRLAND_INSTANCE_SIGNATURE")))
         (and sig (not (string-empty-p sig))))))

(defun unity3d--hyprland-json (&rest args)
  "Run `hyprctl -j' with ARGS and return parsed JSON."
  (with-temp-buffer
    (let ((exit-code (apply #'call-process "hyprctl" nil t nil "-j" args)))
      (unless (zerop exit-code)
        (error "hyprctl %s failed (exit %d): %s"
               (mapconcat #'identity args " ")
               exit-code
               (string-trim (buffer-string))))
      (goto-char (point-min))
      (json-parse-string (buffer-string)
                         :object-type 'alist
                         :array-type 'list
                         :null-object nil
                         :false-object :false))))

(defun unity3d--hyprland-dispatch-focus (target)
  "Dispatch Hyprland Lua focus for TARGET window selector, returning exit code."
  (call-process "hyprctl" nil t nil
                "eval"
                (format "hl.dispatch(hl.dsp.focus({ window = '%s' }))" target)))

(defun unity3d--hyprland-focus-address (address)
  "Focus the Hyprland window with ADDRESS."
  (when (and address (not (string-empty-p address)))
    (with-temp-buffer
      (let ((exit-code (unity3d--hyprland-dispatch-focus
                        (format "address:%s" address))))
        (unless (zerop exit-code)
          (user-error "Hyprland focus %s failed: %s"
                      address (string-trim (buffer-string))))))))

(defun unity3d--hyprland-focus-emacs (&optional address)
  "Focus the Emacs Hyprland window by ADDRESS or `(emacs-pid)'."
  (let ((target (if (and address (not (string-empty-p address)))
                    (format "address:%s" address)
                  (format "pid:%d" (emacs-pid)))))
    (with-temp-buffer
      (let ((exit-code (unity3d--hyprland-dispatch-focus target)))
        (when (and (not (zerop exit-code))
                   (string-prefix-p "address:" target))
          (erase-buffer)
          (setq target (format "pid:%d" (emacs-pid))
                exit-code (unity3d--hyprland-dispatch-focus target)))
        (unless (zerop exit-code)
          (user-error "Hyprland could not focus Emacs (%s): %s"
                      target (string-trim (buffer-string))))))))

(defun unity3d--hyprland-find-unity-window (project-name)
  "Find the Unity Hyprland client address for PROJECT-NAME.
Prefers a mapped Unity window titled \"Game\", otherwise a mapped Unity
window whose title contains PROJECT-NAME."
  (let* ((clients (unity3d--hyprland-json "clients"))
         (unity-clients (seq-filter
                         (lambda (client)
                           (and (equal (alist-get 'class client) "Unity")
                                (not (eq (alist-get 'mapped client) :false))))
                         clients))
         (game-window (seq-find
                       (lambda (client)
                         (string= (or (alist-get 'title client) "") "Game"))
                       unity-clients))
         (project-window (seq-find
                          (lambda (client)
                            (string-match-p
                             (regexp-quote project-name)
                             (or (alist-get 'title client) "")))
                          unity-clients)))
    (alist-get 'address (or game-window project-window))))

(defun unity3d--parse-unity-is-playing-json (output)
  "Extract the Play mode state from `unity --json command script eval' OUTPUT.
Returns `playing', `busy', `stopped', or `unknown'."
  (condition-case nil
      (let* ((parsed (json-parse-string output
                                        :object-type 'alist
                                        :array-type 'list
                                        :null-object nil
                                        :false-object :false))
             (data (if (listp parsed)
                       (alist-get 'data parsed)
                     parsed))
             (val (cond
                   ((and (listp data) (assq 'result data)) (alist-get 'result data))
                   ((and (listp data) (assq 'value data)) (alist-get 'value data))
                   ((and (listp parsed) (assq 'result parsed))
                    (alist-get 'result parsed))
                   (t data))))
        (cond
         ((eq val t) 'playing)
         ((eq val :false) 'stopped)
         ((stringp val)
          (cond
           ((member (string-trim val) '("true" "playing")) 'playing)
           ((member (string-trim val) '("busy" "compiling")) 'busy)
           ((member (string-trim val) '("false" "stopped")) 'stopped)
           (t 'unknown)))
         (t 'unknown)))
    (error 'unknown)))

(defun unity3d--unity-playing-p (trimmed-root)
  "Return non-nil if the Unity project at TRIMMED-ROOT is currently in Play mode."
  (let* ((process-environment (cons (concat "UNITY_PROJECT_PATH=" trimmed-root)
                                    process-environment))
         (default-directory (file-name-as-directory trimmed-root)))
    (with-temp-buffer
      (let ((exit-code (call-process unity3d-cli-executable nil t nil
                                     "--json" "command" "script eval" "--code"
                                     "return UnityEditor.EditorApplication.isPlaying;")))
        (when (zerop exit-code)
          (eq (unity3d--parse-unity-is-playing-json (buffer-string)) 'playing))))))

(defun unity3d--play-watch-editor-unavailable-p (output)
  "Return non-nil when OUTPUT explicitly says no Unity Editor is available."
  (let ((text (downcase output)))
    (or (string-match-p "editor_not_running" text)
        (string-match-p "no running unity editor" text)
        (string-match-p "no editor available" text)
        (string-match-p "no unity editor available" text))))

(defun unity3d--play-watch-retryable-error-p (output)
  "Return non-nil when OUTPUT describes a transient Unity connection failure."
  (let ((text (downcase output)))
    (or (string-match-p "terminal\\.width must be a positive whole number" text)
        (string-match-p
         "\\(?:econnrefused\\|econnreset\\|etimedout\\|connection.*\\(?:closed\\|lost\\|refused\\|reset\\|failed\\|timed out\\)\\|\\(?:closed\\|lost\\|refused\\|reset\\|failed\\|timed out\\).*connection\\|socket.*\\(?:closed\\|hang up\\|reset\\)\\|broken pipe\\|editor.*not responding\\|editor.*temporarily unavailable\\|editor.*reloading\\|editor.*compiling\\|domain reload\\)"
         text))))

(defun unity3d--poll-play-mode-exit (trimmed-root emacs-address)
  "Asynchronously check if Unity has exited Play mode and restore EMACS-ADDRESS."
  (unless (process-live-p unity3d--play-watch-process)
    (let* ((process-environment (cons (concat "UNITY_PROJECT_PATH=" trimmed-root)
                                      process-environment))
           (default-directory (file-name-as-directory trimmed-root))
           (buf (generate-new-buffer " *unity3d-play-watch*")))
      (setq unity3d--play-watch-process
            (make-process
             :name "unity3d-play-watch"
             :buffer buf
             :command (list unity3d-cli-executable
                            "--json" "command" "script eval" "--code"
                            "return UnityEditor.EditorApplication.isPlaying ? \"playing\" : (UnityEditor.EditorApplication.isCompiling || UnityEditor.EditorApplication.isUpdating || UnityEditor.EditorApplication.isPlayingOrWillChangePlaymode) ? \"busy\" : \"stopped\";")
             :connection-type 'pipe
             :noquery t
             :sentinel
             (lambda (proc _event)
               (when (memq (process-status proc) '(exit signal))
                 (let ((output (when (buffer-live-p (process-buffer proc))
                                 (with-current-buffer (process-buffer proc)
                                   (buffer-string))))
                       (exit-code (process-exit-status proc)))
                   (when (buffer-live-p (process-buffer proc))
                     (kill-buffer (process-buffer proc)))
                   (setq unity3d--play-watch-process nil)
                   (cond
                    ((unity3d--play-watch-editor-unavailable-p (or output ""))
                     (unity3d--stop-play-watch)
                     (message "Unity Editor is unavailable; stopped Play mode watcher: %s"
                              (string-trim (or output ""))))
                    ((not (zerop exit-code))
                     (if (unity3d--play-watch-retryable-error-p (or output ""))
                         (unless (equal output unity3d--play-watch-last-error)
                           (setq unity3d--play-watch-last-error output)
                           (message "Unity poll temporarily failed; retrying: %s"
                                    (string-trim (or output ""))))
                       (unity3d--stop-play-watch)
                       (message "Unity play-mode watcher stopped: CLI exit %s: %s"
                                exit-code (string-trim (or output "")))))
                    ((unity3d--play-watch-retryable-error-p (or output ""))
                     (unless (equal output unity3d--play-watch-last-error)
                       (setq unity3d--play-watch-last-error output)
                       (message "Unity poll temporarily failed; retrying: %s"
                                (string-trim (or output "")))))
                    (t
                     (when unity3d--play-watch-last-error
                       (setq unity3d--play-watch-last-error nil)
                       (message "Unity polling recovered; continuing Play mode watch"))
                     (pcase (unity3d--parse-unity-is-playing-json (or output ""))
                       ('playing
                        (setq unity3d--play-watch-saw-playing t))
                       ('busy nil)
                       ('stopped
                        (when (or unity3d--play-watch-saw-playing
                                  (and unity3d--play-watch-start-time
                                       (> (- (float-time) unity3d--play-watch-start-time) 4.0)))
                          (unity3d--stop-play-watch)
                          (when (unity3d--hyprland-p)
                            (unity3d--hyprland-focus-emacs emacs-address))
                          (message "Unity exited Play mode; Emacs focus restored")))
                       ('unknown
                        (unity3d--stop-play-watch)
                        (message "Unity play-mode watcher stopped: unrecognized CLI response: %s"
                                 (string-trim (or output "")))))))))))))))

;;;###autoload
(defun unity3d-play-and-focus ()
  "Focus Unity on Hyprland, enter Play mode, and restore Emacs focus on exit.
Checks whether Unity is already in Play mode first; if not, focuses a
mapped Unity window titled \"Game\" (or containing the project name),
enters Play mode, and restores Emacs focus via Hyprland when Play mode
exits. Signals an error if the current window manager is not Hyprland."
  (interactive)
  (unless (unity3d--hyprland-p)
    (user-error "Window focus switching is currently only supported on Hyprland"))
  (let ((root (unity3d--emacs-project-root)))
    (unless root
      (user-error "Only available in a Unity project"))
    (let* ((trimmed-root (directory-file-name (expand-file-name root)))
           (already-playing (unity3d--unity-playing-p trimmed-root))
           (project-name (file-name-nondirectory trimmed-root))
           (emacs-address (alist-get 'address (unity3d--hyprland-json "activewindow")))
           (unity-address (unity3d--hyprland-find-unity-window project-name)))
      (unless unity-address
        (user-error "No Unity Hyprland window found for project %s" project-name))
      (unity3d--stop-play-watch)
      (unity3d--hyprland-focus-address unity-address)
      (unless already-playing
        (unity3d-cli-command
         "command" "script eval" "--code"
         "return UnityEditor.EditorApplication.isPlaying = true;"))
      (setq unity3d--play-watch-saw-playing already-playing
            unity3d--play-watch-start-time (float-time)
            unity3d--play-watch-timer
            (run-with-timer 0.75 0.75
                            #'unity3d--poll-play-mode-exit
                            trimmed-root emacs-address))
      (message "Watching Unity Play mode; Emacs focus will be restored on exit"))))

;;;###autoload
(defun unity3d-open-scene ()
  "Prompt for a `.unity' scene under Assets/ and open it in Unity."
  (interactive)
  (let ((root (unity3d--emacs-project-root)))
    (unless root
      (user-error "Not in a Unity project"))
    (let ((files (directory-files-recursively (expand-file-name "Assets" root) "\\.unity$")))
      (unless files
        (user-error "No .unity scenes found under Assets/"))
      (let ((scene (completing-read "Unity scene: " files nil t)))
        (unity3d-cli-command "command" "scene open" "--path"
                             (file-relative-name scene root))))))

;;;###autoload
(defun unity3d-new-scene ()
  "Create a new Unity scene at a prompted path under Assets/."
  (interactive)
  (let ((path (read-string "New scene path (under Assets/): " "Assets/Scenes/NewScene.unity")))
    (unity3d-cli-command "command" "scene create" "--path" path "--template" "default")))

;;;###autoload
(defun unity3d-open-editor (&optional project-dir)
  "Open the Unity Editor for PROJECT-DIR or the active Unity project."
  (interactive
   (list (when current-prefix-arg
           (read-directory-name "Unity project: " unity3d-project-root nil t))))
  (unless (executable-find unity3d-cli-executable)
    (user-error "Unity CLI executable not found: %s" unity3d-cli-executable))
  (let ((root (or project-dir
                  (unity3d--emacs-project-root)
                  (unity3d-current-project-dir t))))
    (unless (unity3d--unity-project-root-p root)
      (user-error "Not a Unity project: %s" (or root default-directory)))
    (let* ((trimmed-root (directory-file-name (expand-file-name root)))
           (default-directory (file-name-as-directory trimmed-root))
           (process-environment (cons (concat "UNITY_PROJECT_PATH=" trimmed-root)
                                      process-environment)))
      (with-temp-buffer
        (let* ((exit-code (call-process unity3d-cli-executable nil t nil "open" trimmed-root))
               (output (string-trim (buffer-string))))
          (if (zerop exit-code)
              (message "%s" (if (string-empty-p output)
                                (format "Opening Unity Editor for %s" trimmed-root)
                              output))
            (user-error "Unity CLI failed: %s"
                        (if (string-empty-p output)
                            (format "exit %d" exit-code)
                          output))))))))

;;;###autoload
(defun unity3d-evil-write-and-recompile ()
  "Save the current buffer and recompile Unity if it is a Unity C# buffer."
  (interactive)
  (if (and (derived-mode-p 'csharp-mode 'csharp-ts-mode)
           (unity3d-project-p))
      (progn
        (save-buffer)
        (unity3d-recompile))
    (save-buffer)))

;;;###autoload
(defun unity3d-evil-write-all-and-recompile ()
  "Save all buffers and recompile Unity when called from a Unity project."
  (interactive)
  (let ((in-unity (unity3d-project-p)))
    (save-some-buffers t)
    (when in-unity
      (unity3d-recompile))))

(with-eval-after-load 'evil
  (when (and unity3d-enable-evil-ex-commands
             (fboundp 'evil-ex-define-cmd))
    (evil-ex-define-cmd "wr" #'unity3d-evil-write-and-recompile)
    (evil-ex-define-cmd "war" #'unity3d-evil-write-all-and-recompile)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Roslyn LSP for Unity

;; Roslyn supports workspace/diagnostic separately from per-buffer diagnostics.
;; Keep result IDs per workspace so subsequent pulls are incremental.
(defvar unity3d--roslyn-workspace-result-ids (make-hash-table :test 'eq))
(defvar unity3d--roslyn-workspace-partial-requests (make-hash-table :test 'equal))
(defvar unity3d--roslyn-workspace-request-counter 0)
(defvar unity3d--roslyn-original-progress-function nil)
(defvar unity3d--roslyn-workspace-last-pull-times (make-hash-table :test 'eq))
(defvar unity3d--roslyn-workspace-refresh-timers (make-hash-table :test 'eq))
(defvar unity3d--roslyn-initializing-workspaces (make-hash-table :test 'eq))

(defun unity3d--roslyn-workspace-result-id-table (workspace)
  "Return the per-URI diagnostic resultId table for WORKSPACE."
  (or (gethash workspace unity3d--roslyn-workspace-result-ids)
      (let ((table (make-hash-table :test 'equal)))
        (puthash workspace table unity3d--roslyn-workspace-result-ids)
        table)))

(defun unity3d--roslyn-apply-workspace-diagnostic-report (workspace report)
  "Ingest a single workspace diagnostic REPORT for WORKSPACE."
  (let* ((uri (lsp-get report :uri))
         (kind (lsp-get report :kind))
         (result-id (lsp-get report :resultId))
         (path (and uri (lsp--uri-to-path uri)))
         (ids (unity3d--roslyn-workspace-result-id-table workspace)))
    (when (and uri path)
      (if result-id
          (puthash uri result-id ids)
        (remhash uri ids))
      (when (equal kind "full")
        (lsp-diagnostics--apply-pull-diagnostics
         workspace path kind (lsp-get report :items))))))

(defun unity3d--roslyn-apply-workspace-diagnostic-reports (workspace reports)
  "Ingest a sequence of workspace diagnostic REPORTS for WORKSPACE."
  (when reports
    (seq-doseq (report reports)
      (unity3d--roslyn-apply-workspace-diagnostic-report workspace report))))

(defun unity3d--roslyn-workspace-diagnostics-pending-p (workspace)
  "Return non-nil if WORKSPACE has an in-flight workspace/diagnostic request."
  (let (pending)
    (maphash (lambda (_token request-workspace)
               (when (eq workspace request-workspace)
                 (setq pending t)))
             unity3d--roslyn-workspace-partial-requests)
    pending))

(defun unity3d--roslyn-request-open-buffer-diagnostics (workspace)
  "Request pull diagnostics for every open document in WORKSPACE."
  (dolist (buffer (lsp--workspace-buffers workspace))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (when (buffer-file-name)
          (let ((lsp--cur-workspace workspace))
            (lsp-diagnostics--request-pull-diagnostics workspace)))))))

(defun unity3d--roslyn-diagnostics-request-a (original workspace)
  "Defer Roslyn document diagnostics until project initialization completes."
  (if (and (eq (lsp--client-server-id (lsp--workspace-client workspace))
               'roslyn-unity)
           (gethash workspace unity3d--roslyn-initializing-workspaces))
      nil
    (funcall original workspace)))

(defun unity3d-roslyn-pull-workspace-diagnostics (workspace)
  "Refresh document and workspace diagnostics for WORKSPACE."
  (unless (gethash workspace unity3d--roslyn-initializing-workspaces)
    (unity3d--roslyn-request-open-buffer-diagnostics workspace)
    (if (unity3d--roslyn-workspace-diagnostics-pending-p workspace)
        (message "Roslyn workspace diagnostics are already updating")
      (puthash workspace (float-time) unity3d--roslyn-workspace-last-pull-times)
      (when-let* ((timer (gethash workspace unity3d--roslyn-workspace-refresh-timers)))
        (cancel-timer timer)
        (remhash workspace unity3d--roslyn-workspace-refresh-timers))
      (let ((token (format "emacs-roslyn-workspace-%s-%d"
                           (emacs-pid)
                           (cl-incf unity3d--roslyn-workspace-request-counter))))
        (puthash token workspace unity3d--roslyn-workspace-partial-requests)
        (let ((lsp--cur-workspace workspace))
          (let ((previous-result-ids nil)
                (ids (unity3d--roslyn-workspace-result-id-table workspace)))
            (maphash (lambda (uri result-id)
                       (push (list :uri uri :value result-id) previous-result-ids))
                     ids)
            (lsp-request-async
             "workspace/diagnostic"
             (list :identifier "WorkspaceDocumentsAndProject"
                   :previousResultIds (vconcat (nreverse previous-result-ids))
                   :partialResultToken token)
             (lambda (result)
               (unity3d--roslyn-apply-workspace-diagnostic-reports
                workspace (lsp-get result :items))
               (remhash token unity3d--roslyn-workspace-partial-requests))
             :mode 'detached
             :error-handler
             (lambda (err)
               (remhash token unity3d--roslyn-workspace-partial-requests)
               (message "Roslyn workspace diagnostics failed: %s"
                        (or (lsp-get err :message) err))))))))))

;;;###autoload
(defun unity3d-roslyn-refresh-workspace-diagnostics ()
  "Refresh diagnostics for active `roslyn-unity' workspaces."
  (interactive)
  (unless (fboundp 'lsp-workspaces)
    (user-error "LSP mode is not loaded"))
  (let ((workspaces
         (seq-filter (lambda (workspace)
                       (eq (lsp--client-server-id (lsp--workspace-client workspace))
                           'roslyn-unity))
                     (lsp-workspaces))))
    (if workspaces
        (mapc #'unity3d-roslyn-pull-workspace-diagnostics workspaces)
      (user-error "No Roslyn workspace is active in this buffer"))))

;;;###autoload
(defun unity3d-quickfixlist-diagnostics ()
  "Show diagnostics from the current LSP workspace in quickfixlist-mode."
  (interactive)
  (let ((quickfixlist-directory
         (expand-file-name "../quickfixlist-mode" unity3d--package-dir)))
    (when (file-exists-p
           (expand-file-name "quickfixlist-mode.el" quickfixlist-directory))
      (add-to-list 'load-path quickfixlist-directory)))
  (unless (require 'quickfixlist-mode nil t)
    (user-error "Install quickfixlist-mode or add its directory to `load-path'"))
  (quickfixlist-lsp-diagnostics))

(defun unity3d--roslyn-lsp-object-p (object)
  "Return non-nil if OBJECT is an LSP hash table or plist."
  (or (hash-table-p object)
      (and (listp object)
           (or (null object) (keywordp (car object))))))

(defun unity3d--roslyn-progress-validation-error (params)
  "Return a reason when Roslyn work-done progress PARAMS are malformed."
  (if (not (unity3d--roslyn-lsp-object-p params))
      "progress parameters are not an object"
    (let* ((token (lsp-get params :token))
           (value (lsp-get params :value)))
      (cond
       ((not (or (stringp token) (integerp token)))
        "missing or invalid progress token")
       ((not (unity3d--roslyn-lsp-object-p value))
        "progress value is not an object")
       (t
        (let ((kind (lsp-get value :kind))
              (title (lsp-get value :title))
              (message (lsp-get value :message))
              (percentage (lsp-get value :percentage)))
          (cond
           ((not (member kind '("begin" "report" "end")))
            "missing or invalid progress kind")
           ((and (equal kind "begin") (not (stringp title)))
            "begin progress has no string title")
           ((and message (not (stringp message)))
            "progress message is not a string")
           ((and percentage (not (numberp percentage)))
            "progress percentage is not numeric"))))))))

(defun unity3d--roslyn-handle-progress (workspace params)
  "Apply Roslyn partial reports and safely handle work-done progress."
  (let* ((roslyn-p (and workspace
                        (eq (lsp--client-server-id (lsp--workspace-client workspace))
                            'roslyn-unity)))
         (token (and (unity3d--roslyn-lsp-object-p params)
                     (lsp-get params :token)))
         (request-workspace (gethash token unity3d--roslyn-workspace-partial-requests))
         (progress-error
          (and roslyn-p (unity3d--roslyn-progress-validation-error params))))
    (cond
     (request-workspace
      (let* ((value (lsp-get params :value))
             (reports (and (unity3d--roslyn-lsp-object-p value)
                           (lsp-get value :items))))
        (if (or (null reports) (listp reports) (vectorp reports))
            (unity3d--roslyn-apply-workspace-diagnostic-reports
             request-workspace reports)
          (display-warning 'unity3d
                           "Ignoring malformed Roslyn workspace diagnostic progress"))))
     (progress-error
      (display-warning
       'unity3d
       (format "Ignoring malformed Roslyn progress notification: %s"
               progress-error)))
     (unity3d--roslyn-original-progress-function
      (funcall unity3d--roslyn-original-progress-function workspace params)))))

(defun unity3d--roslyn-handle-log-message (workspace params)
  "Echo initialization warnings and safely log other Roslyn messages."
  (let ((text (lsp-get params :message))
        (type (lsp-get params :type)))
    (cond
     ((and (gethash workspace unity3d--roslyn-initializing-workspaces)
           (equal type 2))
      (when (stringp text)
        (message "%s" text)))
     ((stringp text)
      (lsp--window-log-message workspace params))
     (t nil))))

(defun unity3d--roslyn-schedule-workspace-diagnostics (workspace)
  "Coalesce Roslyn refresh requests and enforce a minimum pull interval."
  (unless (gethash workspace unity3d--roslyn-workspace-refresh-timers)
    (let* ((last-pull (gethash workspace unity3d--roslyn-workspace-last-pull-times))
           (pending (unity3d--roslyn-workspace-diagnostics-pending-p workspace))
           (delay (cond
                   (pending unity3d-roslyn-workspace-refresh-min-interval)
                   (last-pull
                    (max 0.1 (- unity3d-roslyn-workspace-refresh-min-interval
                                (- (float-time) last-pull))))
                   (t 0.1)))
           (timer (run-at-time
                   delay nil
                   (lambda (ws)
                     (remhash ws unity3d--roslyn-workspace-refresh-timers)
                     (if (unity3d--roslyn-workspace-diagnostics-pending-p ws)
                         (unity3d--roslyn-schedule-workspace-diagnostics ws)
                       (unity3d-roslyn-pull-workspace-diagnostics ws)))
                   workspace)))
      (puthash workspace timer unity3d--roslyn-workspace-refresh-timers))))

(defun unity3d--roslyn-workspace-diagnostic-refresh (workspace _params)
  "Schedule a throttled workspace diagnostic pass after a Roslyn refresh request."
  (when (eq (lsp--client-server-id (lsp--workspace-client workspace))
            'roslyn-unity)
    (unity3d--roslyn-schedule-workspace-diagnostics workspace))
  nil)

(defun unity3d--roslyn-after-initialize (workspace)
  "Mark WORKSPACE as initializing until Roslyn finishes project loading."
  (when (eq (lsp--client-server-id (lsp--workspace-client workspace))
            'roslyn-unity)
    (puthash workspace t unity3d--roslyn-initializing-workspaces)))

(defun unity3d--roslyn-routine-project-ready-warning-p (workspace params)
  "Return non-nil for Roslyn's routine project/workspace-ready warning."
  (let* ((client (and workspace (lsp--workspace-client workspace)))
         (server-id (and client (lsp--client-server-id client)))
         (type (lsp-get params :type))
         (msg (lsp-get params :message))
         (case-fold-search t))
    (and server-id
         (string-match-p "roslyn" (symbol-name server-id))
         (equal type 2)
         (stringp msg)
         (string-match-p "\\(?:project\\|workspace\\).*initializ.*complete" msg))))

(defun unity3d--roslyn-handle-show-message (workspace params)
  "Echo initialization warnings and refresh diagnostics when projects are ready."
  (let ((project-ready
         (unity3d--roslyn-routine-project-ready-warning-p workspace params))
        (text (lsp-get params :message))
        (type (lsp-get params :type)))
    (cond
     ((and (gethash workspace unity3d--roslyn-initializing-workspaces)
           (equal type 2))
      (when (stringp text)
        (message "%s" text))
      (when project-ready
        (remhash workspace unity3d--roslyn-initializing-workspaces)
        (unity3d-roslyn-pull-workspace-diagnostics workspace)))
     (project-ready
      (when (stringp text)
        (message "%s" text))
      (remhash workspace unity3d--roslyn-initializing-workspaces)
      (unity3d-roslyn-pull-workspace-diagnostics workspace))
     (t
      (lsp--window-show-message workspace params)))))

(defun unity3d--roslyn-handle-project-initialization-complete (workspace _params)
  "Echo Roslyn project completion and start workspace diagnostics."
  (when (eq (lsp--client-server-id (lsp--workspace-client workspace))
            'roslyn-unity)
    (remhash workspace unity3d--roslyn-initializing-workspaces)
    (lsp--info "%s: Project initialized successfully."
               (lsp--workspace-print workspace))
    (unity3d-roslyn-pull-workspace-diagnostics workspace))
  nil)

(defun unity3d--roslyn-ignore-project-configuration-telemetry (_workspace _params)
  "Ignore Roslyn's project configuration telemetry notification."
  nil)

(defun unity3d--roslyn-project-ready-message-a (original workspace params)
  "Echo Roslyn project-ready messages and start workspace diagnostics."
  (if (unity3d--roslyn-routine-project-ready-warning-p workspace params)
      (progn
        (when-let* ((text (lsp-get params :message)))
          (when (stringp text)
            (message "%s" text)))
        (remhash workspace unity3d--roslyn-initializing-workspaces)
        (unity3d-roslyn-pull-workspace-diagnostics workspace)
        nil)
    (funcall original workspace params)))

(defun unity3d--roslyn-msbuild-environment ()
  "Return MSBuild environment variables injecting Unity analyzers for Roslyn."
  (let ((targets (and unity3d-unity-analyzer-targets
                      (file-exists-p unity3d-unity-analyzer-targets)
                      (expand-file-name unity3d-unity-analyzer-targets)))
        (dll (and unity3d-unity-analyzer-dll
                  (file-exists-p unity3d-unity-analyzer-dll)
                  (expand-file-name unity3d-unity-analyzer-dll))))
    (delq nil
          (list (when targets
                  (cons "CustomAfterMicrosoftCommonTargets" targets))
                (when dll
                  (cons "UNITY_ANALYZER_DLL" dll))))))

(defun unity3d--lsp-semantic-tokens-range-only-p ()
  "Return non-nil when this C# buffer has a range-only LSP token provider."
  (and (derived-mode-p 'csharp-mode 'csharp-ts-mode)
       (seq-some
        (lambda (workspace)
          (let ((provider
                 (lsp-get (lsp--workspace-server-capabilities workspace)
                          :semanticTokensProvider)))
            (and (lsp-get provider :range)
                 (not (lsp-get provider :full)))))
        lsp--buffer-workspaces)))

(defun unity3d--lsp-semantic-tokens-range-feature-a (original method &rest args)
  "Let range-only C# providers satisfy `lsp-mode' full-token feature gate."
  (let ((workspaces (apply original method args)))
    (if (and (equal method "textDocument/semanticTokensFull")
             (derived-mode-p 'csharp-mode 'csharp-ts-mode)
             (null workspaces))
        (funcall original "textDocument/semanticTokensRangeProvider")
      workspaces)))

(defun unity3d--lsp-semantic-tokens-range-update-a (original &rest args)
  "Request the entire C# buffer from range-only semantic-token providers."
  (if (unity3d--lsp-semantic-tokens-range-only-p)
      (lsp--semantic-tokens-request (cons (point-min) (point-max)) t)
    (apply original args)))

(defun unity3d--lsp-semantic-tokens-range-response-a (original response)
  "Cache range-only token responses without scheduling an unsupported full request."
  (if (unity3d--lsp-semantic-tokens-range-only-p)
      (progn
        (cl-assert (plist-get lsp--semantic-tokens-cache :_region))
        (lsp--semantic-tokens-putcache :response response))
    (funcall original response)))

(defun unity3d--setup-roslyn-lsp ()
  "Register the `roslyn-unity' LSP client and range-token/diagnostic handlers."
  (when unity3d-enable-roslyn-lsp
    (advice-add 'lsp--find-workspaces-for :around
                #'unity3d--lsp-semantic-tokens-range-feature-a)
    (advice-add 'lsp-diagnostics--request-pull-diagnostics :around
                #'unity3d--roslyn-diagnostics-request-a)
    (advice-add 'lsp-semantic-tokens--request-update :around
                #'unity3d--lsp-semantic-tokens-range-update-a)
    (advice-add 'lsp--semantic-tokens-ingest-range-response :around
                #'unity3d--lsp-semantic-tokens-range-response-a)
    (advice-add 'lsp--window-show-message :around
                #'unity3d--roslyn-project-ready-message-a)
    (lsp-register-custom-settings
     '(("csharp|background_analysis.dotnet_analyzer_diagnostics_scope" "openFiles")
       ("csharp|background_analysis.dotnet_compiler_diagnostics_scope" "fullSolution")))
    (unless (eq lsp-progress-function #'unity3d--roslyn-handle-progress)
      (setq unity3d--roslyn-original-progress-function lsp-progress-function
            lsp-progress-function #'unity3d--roslyn-handle-progress))
    (let ((request-handlers (make-hash-table :test 'equal))
          (notification-handlers (make-hash-table :test 'equal)))
      (puthash "workspace/diagnostic/refresh"
               #'unity3d--roslyn-workspace-diagnostic-refresh
               request-handlers)
      (puthash "window/showMessage"
               #'unity3d--roslyn-handle-show-message
               notification-handlers)
      (puthash "window/logMessage"
               #'unity3d--roslyn-handle-log-message
               notification-handlers)
      (puthash "workspace/projectInitializationComplete"
               #'unity3d--roslyn-handle-project-initialization-complete
               notification-handlers)
      (puthash "workspace/projectConfigurationTelemetry"
               #'unity3d--roslyn-ignore-project-configuration-telemetry
               notification-handlers)
      (lsp-register-client
       (make-lsp-client
        :new-connection
        (lsp-stdio-connection
         (lambda ()
           (list unity3d-roslyn-language-server "--stdio" "--autoLoadProjects"))
         (lambda ()
           (and unity3d-roslyn-language-server
                (or (file-executable-p unity3d-roslyn-language-server)
                    (executable-find unity3d-roslyn-language-server)))))
        :major-modes '(csharp-mode csharp-ts-mode)
        :priority 10
        :server-id 'roslyn-unity
        :activation-fn (lsp-activate-on "csharp")
        :environment-fn #'unity3d--roslyn-msbuild-environment
        :initialized-fn #'unity3d--roslyn-after-initialize
        :request-handlers request-handlers
        :notification-handlers notification-handlers)))))

(with-eval-after-load 'lsp-mode
  (unity3d--setup-roslyn-lsp))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Dape Unity debugger

(defun unity3d--setup-dape ()
  "Register DotRush's Unity Mono debug adapter in `dape-configs'."
  (when (and unity3d-enable-dape unity3d-dape-monodbg-path)
    (setf (alist-get 'unity dape-configs)
          `(modes (csharp-mode csharp-ts-mode)
            ensure dape-ensure-command
            command "dotnet"
            command-args (,unity3d-dape-monodbg-path)
            command-cwd dape-command-cwd
            :currentDirectory dape-cwd
            :type "unity"
            :request "attach"))))

(with-eval-after-load 'dape
  (unity3d--setup-dape))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Keymap & minor mode

(defvar unity3d-mode-map (make-sparse-keymap)
  "Keymap for `unity3d-mode'.")

(defvar unity3d--command-map (make-sparse-keymap)
  "Prefix keymap for Unity3D commands.")

(defvar unity3d--bound-command-prefix nil
  "Previously bound `unity3d-command-prefix' in `unity3d-mode-map'.")

(defun unity3d--refresh-mode-map ()
  "Rebuild Unity3D keymaps using `unity3d-command-prefix'."
  (when unity3d--bound-command-prefix
    (define-key unity3d-mode-map unity3d--bound-command-prefix nil))
  (setcdr unity3d--command-map nil)
  (define-key unity3d--command-map unity3d-find-doc-key #'unity3d-find-doc)
  (define-key unity3d--command-map unity3d-find-cs-reference-key
    #'unity3d-find-cs-reference)
  (define-key unity3d--command-map (kbd "r") #'unity3d-recompile)
  (define-key unity3d--command-map (kbd "e") #'unity3d-check-script-errors)
  (define-key unity3d--command-map (kbd "p") #'unity3d-toggle-play)
  (define-key unity3d--command-map (kbd "P") #'unity3d-play-and-focus)
  (define-key unity3d--command-map (kbd "a") #'unity3d-toggle-pause)
  (define-key unity3d--command-map (kbd "s") #'unity3d-open-scene)
  (define-key unity3d--command-map (kbd "n") #'unity3d-new-scene)
  (define-key unity3d--command-map (kbd "o") #'unity3d-open-editor)
  (define-key unity3d--command-map (kbd "D")
    #'unity3d-roslyn-refresh-workspace-diagnostics)
  (define-key unity3d--command-map (kbd "l")
    #'unity3d-quickfixlist-diagnostics)
  (define-key unity3d-mode-map unity3d-command-prefix unity3d--command-map)
  (setq unity3d--bound-command-prefix unity3d-command-prefix)
  (define-key unity3d-mode-map (kbd "C-b") #'switch-to-prev-buffer)
  (define-key unity3d-mode-map (kbd "C-M-b") #'switch-to-next-buffer))

(unity3d--refresh-mode-map)

;;;###autoload
(define-minor-mode unity3d-mode
  "Toggle unity3d mode."
  :init-value nil
  :global nil
  :lighter " unity3d"
  :keymap unity3d-mode-map
  :group 'unity3d)

(defun unity3d--activate-yasnippet-mode ()
  "Activate snippets bundled with `unity3d' in the current buffer."
  (yas-activate-extra-mode 'unity3d-mode))

(with-eval-after-load 'yasnippet
  (when (file-directory-p unity3d--snippets-dir)
    (add-to-list 'yas-snippet-dirs unity3d--snippets-dir t)
    (add-hook 'unity3d-mode-hook #'unity3d--activate-yasnippet-mode)
    (yas-reload-all)
    (dolist (buffer (buffer-list))
      (with-current-buffer buffer
        (when (bound-and-true-p unity3d-mode)
          (unity3d--activate-yasnippet-mode))))))

;;;###autoload
(defun unity3d-maybe-enable-mode ()
  "Enable `unity3d-mode' in Unity project buffers and disable it elsewhere."
  (when unity3d-auto-enable
    (let ((enable (or (and (unity3d--emacs-project-root) t)
                      (and (unity3d--inside-reference-dir-p default-directory) t))))
      (unless (eq (not (null unity3d-mode)) enable)
        (unity3d-mode (if enable 1 -1))))))

(add-hook 'unity3d-mode-hook
          (lambda ()
            (if unity3d-mode
                (unity3d-detect-current-project)
              (unless (unity3d--emacs-project-root)
                (setq unity3d-current-project nil)))))

(add-hook 'find-file-hook #'unity3d-detect-current-project)
(add-hook 'find-file-hook #'unity3d-maybe-enable-mode)
(add-hook 'dired-mode-hook #'unity3d-detect-current-project)
(add-hook 'dired-mode-hook #'unity3d-maybe-enable-mode)
(add-hook 'projectile-after-switch-project-hook #'unity3d-detect-current-project)
(add-hook 'projectile-after-switch-project-hook #'unity3d-maybe-enable-mode)
(when (boundp 'window-buffer-change-functions)
  (add-hook 'window-buffer-change-functions #'unity3d--on-buffer-change))
(when (boundp 'window-selection-change-functions)
  (add-hook 'window-selection-change-functions #'unity3d--on-buffer-change))

(ignore-errors
  (unity3d-detect-current-project)
  (unity3d-maybe-enable-mode))

(provide 'unity3d)
