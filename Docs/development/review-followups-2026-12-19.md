# Review follow-ups — filterinteractions, December 2026

Consolidated leftovers from the release-review gauntlet (2 branch reviewers,
4 whole-JASP reviewers, 3 sequential final reviews — all findings triaged:
small ones fixed in the branch, the rest collected here). Items are tagged
[branch] (fix on this branch or its successor) or [upstream] (not this
branch's code / needs its own PR / needs an owner decision).

## Decisions already made by the human

- OSF/DB credential migration: approved direction (SecretVault), migration
  landed; ODM follow-up below. Difficulty was assessed as ~1-2h.
- Ephemeral Autostat RPC server: accepted, verified it never stays enabled
  (released on all six completion/failure paths).
- MSIX store manifest's literal "1" patch digit: intentional (Rens);
  documented in the manifest so nobody re-flags it.

## Upstream tickets recommended

1. [upstream] `AsyncLoader::saveTask` dereferenced `DataSetPackage::pkg()`
   unguarded (loader thread, queued save outliving the session -> segfault).
   Guarded on this branch; the fix belongs upstream too.
2. [upstream] `DatabaseConnectionInfo::toJson(forJaspFile=true)` is never
   called — DB-imported datasets carry the PLAINTEXT database password in
   the .jasp archive (databaseconnectioninfo.cpp:17 default false).
   Pre-existing; ironic next to the vault work.
3. [upstream] Loader-thread Column deletion vs queued model signals: the
   intermittent `testCliSyncExportWaitsForAnalysesToSettle` assert
   ("Called object is not of the correct type" in a queued
   `DataSetBaseNode::rowCountChanged` delivery during syncPackage).
   Mechanism + stack evidence: fix = delete Columns on the GUI thread
   (deferred delete), QPointer-guard the self-connections, or
   removePostedEvents at the foreign-thread destruction points. The branch
   only widens the window slightly (more GUI-thread work during the
   mutation window). Evidence log was at /tmp/opencode/flaky_run_4.log
   (ephemeral; reproduce with ~15 runs of the single test).
4. [upstream] `jaspModuleBundleManager.R`: module update can destroy a
   working install when the new bundle is incomplete — old version
   uninstalled BEFORE the repair is verified, repair return value ignored,
   old manifest deleted instead of moved aside. Needs a submodule PR +
   reconciliation with the AGENTS.md "non-destructive install" convention.
   Also its manifest matching is regex-substring based (name "jasp"
   matches everything; anchor it).

## Branch-scoped, next cycle

- [branch] `write_report` RPC method bypasses the spec pipeline (bare
  registerMethod at Desktop/analysis/analyses.cpp; every other spec'd
  method uses registerMethodByName with validation/defaults/result
  checks). Switching it needs a gate-test run: params that previously
  arrived raw would start being validated.
- [branch] i18n of the `LoaderException` error surface
  (Desktop/data/importers/jaspimporter.cpp:98,102, exporters, datasetloader,
  asyncloader): std::string plumbing is structurally untranslatable;
  translate at the display boundary. The two loop messages are DONE
  (QT_TRANSLATE_NOOP + WorkspaceMessages context).
- [branch] Translated loop messages persist translated (Filters.errorMsg
  rides in the .jasp): a cycle saved in locale A and reopened in locale B
  leaves a stale "loop found" message until the filter's next run. Proper
  fix: persist an untranslated sentinel, translate at display.
- [branch] `DataSet::insertColumns` QAIM override nests a second
  begin/endInsertColumns pair inside the outer one on the undo path
  (dataset.cpp:1957-1979) — extract a non-signalling insertColumnsImpl.
  The off-by-one in the announced range is already fixed.
- [branch] Dead code sweep leftovers: `DATASETVIEW_DEBUG_CREATION` /
  `DATASETVIEW_DEBUG_VIEWPORT` #ifdefs no build can enable;
  `IGNORE_BOOST`, `NO_LOCALE_SUPPORT`, `QT_DIR` same class.
- [branch] Unexported test coverage (cheap slots): vault GUI consumers
  (osf.cpp/databasefilemenu.cpp — needs an extraction seam first; manual
  checklist exists in the review notes), the data_load prune cap edge.

## Structural (next development cycle, roughly in ROI order)

1. [branch] Split `PreferencesModel` (94 Q_PROPERTYs, construction-order
   traps documented in AGENTS.md) into an early immutable config + the QML
   model; add construction-order guards.
2. [branch] Retire the bool-returning signals `checkDoSync` /
   `askUserForExternalDataFile` (datasetpackage.h) — their value depends
   on slot invocation order across three connections, one direct-connected
   from the loader thread. Correctness landmine on the sync hot path.
   Also delete the dead bool `enginesInitializingSignal()`.
3. [branch] Move Qt Quick out of CommonData (qutils.h includes
   QQuickItem; scriptconstructormodel is a drag-and-drop model living in
   the data library) — re-establishes "CommonData = no Qt Quick" and
   shrinks the fq/tq boundary churn.
4. [branch] Unify engine-control code ownership: EngineSync/
   EngineRepresentation compile into JASPDesktopLib while living under
   Engine/; extract a shared engine-control library or stop the Desktop
   embedding (JASPEngine's vestigial QMLComponents link is already gone).
5. [branch] Suites for the untested subsystems: AutostatReport (shipped
   #6499, zero coverage), jaspConfiguration TOML parser, module
   install/upgrade path, ipcchannel mailbox semantics (latest-wins +
   idle-gate — the documented deadlock class deserves a unit test with a
   fake clock), the RPC dispatcher.
6. [branch] Decompose MainWindow (3572 lines, 213 connects, owns seven
   singletons) and EngineSync (scheduler + QAbstractListModel + process
   supervisor + queue processor in one 1698-line singleton).
7. [branch] Factor the DataSetPackage signal-relay web (~25 hand-written
   1:1 forwards) — each new Workspace signal costs three edits.
8. [branch] Name the magic "---" filter-name/menu-separator sentinel
   (two unrelated meanings that meet in the filter domain); constexpr the
   engine timing macros with units (ENGINE_KILLTIME 750 — ms?).
9. [branch] Pin or vendor-out the in-tree third-party trees
   (Common/json ~6k lines, toml.h ~17k lines).
10. [branch] Decide the fates: modules/ribbonmodel external-edit signals
    (feature whose second half never landed — now deleted; restore or
    forget), `Tools/ubuntu/` deb packaging (stale at 0.9.0.7 — maintained
    channel or prune?), module-facing "dead" QML (BayesFactorType.qml etc.
    — mark as public module API or delete).

## Questions that still need an owner

- [upstream] QSettings-stored OSF/DB passwords use the repo-published
  SimpleCrypt key (obfuscation). 1.0's SECURITY.md should either document
  this as a known limitation or the migration should complete (ODM +
  GITHUB_PAT in preferencesmodel.cpp).
- [upstream] Ubuntu CI builds freexl from the pinned fork commit now (this
  branch), but the Windows/macOS workflows' native deps should be audited
  for the same unpinned-clone pattern.
