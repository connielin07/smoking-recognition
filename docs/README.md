# Documentation

## Current implementation and usage

- [Apple development setup](apple-development-setup.md): local tooling, signing and build entry points.
- [Binary recordings and CSV export](binary-recordings.md): format, durable receipts, server/iPhone storage, migration, permissions and installed-build checks.
- [Sampling rates](sampling-rates.md): 20/30/50/60 Hz selection, timestamp preservation and acquisition-power limits.
- [Sensor and chunk contract](sensor-contract.md): identity, units, metadata, recovery and retention.
- [Background feasibility](background-validation.md): normal versus research builds and acceptance gates.
- [Physical test runbook](physical-test-runbook.md) and [blank validation template](physical-validation-template.md): reproducible device testing.
- [Website and annotation guide](../research-web/README.md): labels, CSV inspection, access controls and recoverable deletion.
- [Offline research tools](../research/README.md): CSV quality checks, preparation and historical evidence evaluation.

No model training or trained inference is implemented. The offline tools consume CSV and the v1 label dictionary; newer website activity labels still need an explicit versioned mapping. The receipt evaluator assumes historical CSV transport hashes, so it must not certify the new binary transport path without an update. App installation and software tests do not replace physical binary transfer or battery measurements.

## Historical plans and measured results

These documents retain their original dates, results and limitations. They are evidence or proposals, not current feature checklists.

- [October 11 proposal](next-steps-20261011.md) and [v1 pilot protocol](experiment-protocol.md).
- [October 11–12 implementation and validation log](implementation-validation-20261011.md).
- [20 Hz physical data-flow summary](watch-test-summary-20261012.md).
- [October 17 50 Hz long-trial comparison](watch-50hz-long-comparison-20261017.md).

Raw data, traces, device backups and generated plots remain local and ignored by Git. Links into `research-output/` require those preserved local files. Build artifacts under `build/`, `.dart_tool/`, `tmp/physical-research/` and `tmp/research-validation/` are disposable and must be regenerated before following installation commands.

- [Research schemes and on-device activity training](activity-training.md): import, LOSO validation, model persistence and MATLAB comparison.
