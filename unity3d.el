;;; unity3d.el --- minor mode for Unity3D Projects -*- Mode: Emacs-Lisp; lexical-binding: t -*-

(require 'cl-lib)
(require 'browse-url)
(require 'dired-aux)
(require 'eww)
(require 'subr-x)
(require 'url)

(defun unity3d--home-dir ()
  "Return the user's home directory from $HOME."
  (file-name-as-directory (or (getenv "HOME") (expand-file-name "~"))))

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
  (file-name-as-directory (expand-file-name "documents/unity" (unity3d--home-dir)))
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

(defvar unity3d-rgrep-unity3d-extensions "*.cs")

(defun unity3d--unity-project-root-p (dir)
  "Return non-nil if DIR is a Unity project root."
  (and dir
       (file-directory-p dir)
       (file-exists-p
        (expand-file-name "ProjectSettings/ProjectVersion.txt" dir))))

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

(defun unity3d-dired-open-marked-files ()
  "Display marked Dired files using `unity3d--open-doc-file'."
  (interactive)
  (let ((marked-files (dired-get-marked-files)))
    ;; mark current file if no files are marked
    (when (= (length marked-files) 0)
      (dired-mark nil)
      (setq marked-files (dired-get-marked-files)))
    (dolist (file marked-files)
      (unity3d--open-doc-file file)))
  ;; 13 corresponds to the default char returned by the interactive command
  (dired-unmark-all-files 13)
  (kill-buffer (current-buffer)))

(defun unity3d-search-doc (pattern)
  "Search local Unity documentation for PATTERN."
  (interactive
   (let* ((word (unity3d-current-word-or-region))
          (input (read-string "Search doc: " word 'unity3d-find-doc-history)))
     (list (if (string= input "") word input))))
  (unity3d-find-doc pattern))

(defvar unity3d-mode-map (make-sparse-keymap)
  "Keymap for `unity3d-mode'.")

(defvar unity3d--command-map (make-sparse-keymap)
  "Prefix keymap for Unity3D commands.")

(defun unity3d--refresh-mode-map ()
  "Rebuild Unity3D keymaps using `unity3d-command-prefix'."
  (setq unity3d-mode-map (make-sparse-keymap)
        unity3d--command-map (make-sparse-keymap))
  (define-key unity3d--command-map unity3d-find-doc-key #'unity3d-find-doc)
  (define-key unity3d--command-map unity3d-find-cs-reference-key
    #'unity3d-find-cs-reference)
  (define-key unity3d-mode-map unity3d-command-prefix unity3d--command-map)
  (define-key unity3d-mode-map (kbd "<C-M-=>") #'unity3d-find-cs-reference)
  (define-key unity3d-mode-map (kbd "<C-return>") #'unity3d-search-doc)
  (define-key unity3d-mode-map (kbd "M-o") #'switch-to-prev-buffer)
  (define-key unity3d-mode-map (kbd "C-M-o") #'switch-to-next-buffer))

(unity3d--refresh-mode-map)

(define-minor-mode unity3d-mode
  "Toggle unity3d mode."
  :init-value nil
  :global nil
  :lighter " unity3d"
  :keymap 'unity3d-mode-map
  :group 'unity3d)

(add-hook 'unity3d-mode-hook
          (lambda ()
            (if unity3d-mode
                (progn
                  (unity3d-detect-current-project)
                  (define-key dired-mode-map (kbd "M-o") 'unity3d-dired-open-marked-files))
              (setq unity3d-current-project nil)
              (define-key dired-mode-map (kbd "M-o") nil))))

(add-hook 'find-file-hook #'unity3d-detect-current-project)
(add-hook 'dired-mode-hook #'unity3d-detect-current-project)
(add-hook 'projectile-after-switch-project-hook #'unity3d-detect-current-project)
(when (boundp 'window-buffer-change-functions)
  (add-hook 'window-buffer-change-functions #'unity3d--on-buffer-change))
(when (boundp 'window-selection-change-functions)
  (add-hook 'window-selection-change-functions #'unity3d--on-buffer-change))

(ignore-errors (unity3d-detect-current-project))

(provide 'unity3d)
