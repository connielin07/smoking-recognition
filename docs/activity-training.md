# Research schemes and iPhone KNN training

This feature trains a default model from researcher-labelled data on the phone.
It does not perform pseudo-label personalization or enable the daily smoking
recognizer. Low classification accuracy remains a separate research problem
from cross-platform numerical agreement.

## Build and install

Open `ios/Runner.xcworkspace` in Xcode. Select the shared `research` scheme for
iPhone, or `SmokingWatch-Research` for the Watch. Run/Test uses Debug-research,
Profile uses Profile-research, and Archive uses Release-research. The ordinary
Runner and SmokingWatch schemes retain their existing configurations.

Research configurations own Dart/Swift RESEARCH_DIAGNOSTICS, Watch Research
Info.plist and HealthKit entitlements. Generated.xcconfig is not the source of
these switches. Both app variants keep their existing bundle IDs and data;
they replace each other on installation and cannot coexist.

For a signed physical Release build:

```sh
sh tool/build_physical_research.sh
```

Install `tmp/physical-research/Build/Products/Release-research-iphoneos/Runner.app`
on the iPhone first, then its embedded `Watch/SmokingWatch.app` on the Watch.
Use `flutter run --flavor research -d PHONE_ID` for interactive Flutter work.
`sh tool/build_research_validation.sh` checks Research simulator builds.
Switching back to Runner disables the Dart entry and native training channels.
Research Watch runtime retains its existing walking-workout permissions and
background acceptance limitations; training runs only on the iPhone.

## Use the app

1. Run MATLAB labeling, then training with ExportPhonePackage enabled. Select
   a JSON destination. Transfer it to the phone using Files/AirDrop.
2. Open Settings → Research 模型訓練 → 匯入已標註資料. Review sample counts and
   synchronization warnings. Import validates integrity, schema and timestamps.
3. Tap 開始 LOSO 驗證. Each subject is held out once; no test data contributes
   to standardization. Progress and cancellation are available.
4. Review fold/overall window and offline sample Accuracy, macro Precision,
   Recall, F1 and class-ordered 0–8 confusion matrices. Unknown denominators
   are null, displayed as a dash. Sample predictions overwrite overlaps in
   chronological window order and extend the final prediction to the tail.
5. Tap 匯出結果 / AirDrop to share result.json. Enable both export and import
   in MATLAB training, select the dataset export and returned result, and
   inspect phone_comparison in Workspace. Dataset IDs must match.
6. Tap 使用全部資料建立預設模型 to fit all labelled windows, then use
   重新載入模型並測試 to verify persisted inference. This all-data model is
   not an out-of-subject evaluation and does not replace the daily recognizer.

The phone computes all 36 features, majority GT, training mean/sample standard
deviation and exhaustive 3-NN independently in Double. Reference values in the
package are used only to validate features and compare predictions. A zero
training standard deviation uses divisor 1. Vote ties select the smallest
class; equal-distance neighbors use training row order. MATLAB explicitly
resolves floating-point score ties within 1e-12 to the smallest class.

Parity requires absolute Accuracy differences ≤ 0.01 for every fold and the
pooled results, for both window and sample evaluations. Prediction mismatches
and maximum feature error are also reported. Feature tolerance is
1e-10 + 1e-8 × abs(reference). No phone hyperparameters are selected using the
held-out subjects.

## Local storage and API

All training storage is under the private app directory
`Library/Application Support/ActivityTraining/`:

- `Datasets/<sha256>/dataset.json` and summary.json: imported labelled inputs.
- `Evaluations/<run_id>/result.json`: window identities/features, predictions,
  per-trial sample predictions, fold and pooled metrics, reference comparison,
  runtime, creation time and parity status.
- `Models/<model_id>/model.json`: version, dataset ID, WS/SP, learned mean,
  scales, standardized training features and labels.
- `state.json`: current dataset, evaluation and model identifiers.

Atomic writes preserve previous complete models on failure. Reopening the app
restores the current identifiers and results. Original WatchRecordings are
untouched; training data and models are not automatically uploaded.

The research-only MethodChannel `smoking/activity_training` supports status,
import, evaluate, trainDefault, verifyModel, cancel and export. The EventChannel
`smoking/activity_training_progress` reports busy/progress/result summaries.
Full arrays stay in native storage, not the Flutter event stream.

For physical acceptance automation only, launch the research app with
`--activity-validate FILE.json` after copying the package into Documents. This
runs the same importer/evaluator/model save path as the UI. Launch with
`--activity-verify-model` after a process restart to write model_reload.json.
These hooks are absent from ordinary builds.

## Tests

```sh
sh tool/test_activity_training.sh
flutter analyze
flutter test
```

Run MATLAB tests with `runtests('matlab/tests')`. The native script optionally
takes a dataset package and an output result path to perform full parity checks.
Physical device acceptance results are recorded below after execution.

## Physical acceptance — 2026-11-29

Research Release was built, signed, installed and launched on iPhone 17 Pro
(iOS 26.6) and Apple Watch Series 11. The phone executed the training pipeline;
the Watch research app launched successfully. This change does not establish
new long-duration/background recording acceptance.

All 15 trials (203,274 retained samples, 4,041 windows) were imported. Phone
features matched MATLAB with maximum absolute error 1.8189894035458565e-11.
All 4,041 window predictions matched, and fold/overall window and sample
Accuracy differences were zero. MATLAB independently imported the returned
phone result, checked window identities/GT/features and recomputed metrics.

| Held-out subject | Window Accuracy | Offline sample Accuracy | MATLAB difference |
| --- | ---: | ---: | ---: |
| 01 | 21.7873% | 21.4607% | 0 percentage points |
| 30 | 38.7969% | 39.0122% | 0 percentage points |
| 47 | 26.4935% | 27.0824% | 0 percentage points |
| Pooled | 28.4088% | 28.5865% | 0 percentage points |

These low accuracies remain a model/data-quality limitation. Numerical parity
is not a claim that recognition is ready for daily use. Automatic synchronization
candidates remain video-unverified; existing annotation averages are unchanged.

The all-data model was persisted and reloaded after terminating/restarting the
phone app. Raw recording listing remained 54 CSV and 24 BIN files after upgrade.
Local ignored evidence: `tmp/activity-validation/iphone/`, model_reload.json,
dataset.json, and comparison.mat. The UI is covered by Flutter tests; the actual
share-sheet/AirDrop gesture and document-picker navigation still need a manual
UI check. Physical acceptance used the research launch hooks and devicectl file
transfer rather than claiming those manual gestures were exercised.
