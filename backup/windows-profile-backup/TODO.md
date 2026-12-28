# Windows profile backup roadmap

- [ ] Run a full backup and restore drill on a disposable Windows profile with locked files, long paths and non-ASCII names. Compare restored files with a reference manifest.
- [ ] Exercise low disk space, an interrupted copy and a denied VSS request. Verify earlier archives remain intact.
- [ ] Test OneDrive Files On-Demand with a second computer and document how to verify cloud availability.
- [ ] Add configurable exclusions and a summary of skipped paths.
- [ ] Test interactive encrypted recovery, including a wrong password, and document unattended options that avoid plaintext credentials.
