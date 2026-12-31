enum Completions {
  static let zsh = """
    #compdef quickmp4

    _arguments -s -S \\
      '(-o --output)'{-o,--output}'[save as this file or into this folder]:output:_files' \\
      '(-n --dry-run)'{-n,--dry-run}'[show what would happen, and write nothing]' \\
      '--overwrite[replace files that already exist]' \\
      '--allow-damaged[save what can be saved from a damaged file]' \\
      '--skip-picture-subtitles[leave picture subtitles out]' \\
      '(-v --verbose)'{-v,--verbose}'[show where the log is]' \\
      '--finder[convert in the menu bar]' \\
      '(- *)--install-finder[add QuickMP4 to Finder]' \\
      '(- *)--uninstall-finder[remove QuickMP4 from Finder]' \\
      '(- *)--doctor[check that everything is installed]' \\
      '(- *)--completions[print completions]:shell:(zsh)' \\
      '(- *)--version[print the version]' \\
      '(- *)'{-h,--help}'[show help]' \\
      '*:video:_files -g "*.(\(CodecRules.sourceExtensions.sorted().joined(separator: "|")))(#q-.)"'
    """
}
