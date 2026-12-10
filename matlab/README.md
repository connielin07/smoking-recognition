# MATLAB：先標籤，再訓練

依序在 MATLAB 開啟並按 **Run**：

1. **`label_activity_data.m`**：三人 KVA 平均、同步、裁切與活動標籤。
2. **`train_activity.m`**：利用 Workspace 的標籤 table 做受試者分組驗證、RF 視窗搜尋、六模型訓練與評估。

另外提供 `train_activity_holdout.m`：15 次試驗留 1 次最後測試，其餘 14 次內部調參。

三支都是 script。不需要 `addpath`、函式參數或載入中間檔案；不保存 CSV、MAT、PNG、模型或報告檔案；XGBoost 匯入時使用暫存 JSON，完成或失敗後刪除。結果留在 Workspace，圖形開在 Figure。

主要對照第 9 份講義與三支參考：`PAMAP2.m` 的切窗／mode GT／分組／回填、`FallAllD.m` 的八統計／集成模型、`humanActivityRecognitionUsingSmartphones.m` 的 SVM／模型比較。採 `%%` 分段、`for` 迴圈、基本索引及中文註解。三份參考程式不修改。local functions 協助讀檔、驗證、切窗、內部搜尋、分類與圖形；主流程以 script 的分段與迴圈呈現。

## 第一步：label_activity_data.m

開頭使用 `clc; clear; close all;`，會清除 Workspace、Command Window 及舊 Figure。資料資料夾放在 `.m` 同層：

```text
matlab/
  label_activity_data.m
  train_activity.m
  60Hz_01/
    subject01_60Hz_trial01.csv
  kva_01/
    subject01_60Hz_trial01_rater01.kva
    subject01_60Hz_trial01_rater30.kva
    subject01_60Hz_trial01_rater47.kva
```

自動找所有 `60Hz_*`、`kva_*` 內符合目前命名的檔案，支援新增受試者與試驗。不再解析 IMG 或舊版檔名。

### 三人標註與版本

- 同一個 rater ID 在所有試驗應代表同一人；不要求編號連續。
- 可以加 `_v02.kva` 等修訂版本。無版本視為 v01，同一人只取最高數字版本。
- 同一最高版本重複時回報錯誤，不猜選；不同標註者各一份等權平均。
- 少於三位標註者時使用現有來源並警告；沒有來源則跳過。
- 每份被選取的 KVA 須有 31 個有效時間點：排序後第 1 個為同步點，後面為 15 段活動起訖。忽略 Name、Comment。
- 每個來源先用 `AverageTimeStampsPerFrame × VideoFramerate` 換算為秒，再逐位置平均，原始 Timestamp 平均值也保留。

### 自動同步、裁切與標籤

合成加速度為 `sqrt(ax²+ay²+az²)`，不平滑或改寫訊號。開頭設定：

```matlab
PeakSearchSeconds = 10;
MinPeakRise = 4;
MinPeakProminence = 3;
NoiseMultiplier = 6;
```

前 0.5 秒至少三筆，取中位數為 baseline；noise 為 `1.4826 × median(abs(accMagnitude-baseline))`。在 0.5–10 秒取第一個合格局部峰，不取最大峰：高度至少為 `baseline+max(MinPeakRise,NoiseMultiplier*noise)`；相對左右各 0.25 秒的最低值，兩側落差都至少為 MinPeakProminence。左右時間範圍須完整，平頂取最早樣本。

```text
活動邊界 Unix 秒 = 同步峰 Unix 秒 + 平均活動邊界秒 − 平均 KVA 同步點秒
```

刪除峰值前的資料，保留峰值當筆，原始 Unix 時間、sequence 及其他數值不重新編號或修改。固定偏移不校正長時間時鐘漂移。區間採 `[start,end)`；空檔、同步峰至第一活動之前及最後活動之後皆標 0。

| activity_id | 活動 |
| --- | --- |
| 0 | 暫停、過渡及活動區間之外 |
| 1 | 抽菸 |
| 2 | 使用手機 |
| 3 | 用手吃東西 |
| 4 | 用杯子喝水 |
| 5 | 使用筷子 |
| 6 | 用瓶子喝水 |
| 7 | 使用湯匙 |
| 8 | 推眼鏡 |

15 段活動順序：`2 → 1 → 3 → 1 → 4 → 1 → 5 → 1 → 6 → 1 → 7 → 1 → 8 → 1 → 2`。

### Workspace 與圖形

每次試驗一個 `subjectXX_trialYY` table，固定 11 欄：

```text
session_id, sequence, timestamp_unix_s, watch_uptime_s,
ax_m_s2, ay_m_s2, az_m_s2, gx_deg_s, gy_deg_s, gz_deg_s, activity_id
```

另外保留：

- `keyframe_times`：平均時間、對齊時間、來源檔案／來源時間、rater ID 與選用版本；cell 欄位可展開查看。
- `sync_summary`：同步候選峰、裁切筆數、來源數、rater ID／版本、門檻與處理狀態。
- 每個成功試驗一個 Figure，顯示加速度、門檻與候選峰。

錯誤試驗保留 11 欄空 table，原因記錄在 sync_summary。活動邊界超出感測資料時提出警告，只標記實際樣本，不壓縮時間。**找峰門檻是本專案工程預設，不是講義指定或已驗證的同步演算法；video_verified=false，仍須與影片確認。**

## 第二步：兩種訓練方式

先 Run `label_activity_data.m`，再依目的 Run 下列其中一支：

| 程式 | 外層最後測試 | 內部調參 |
| --- | --- | --- |
| `train_activity.m` | 每次保留一位完整受試者，共三輪 LOSO | 在其他受試者中輪流一人驗證；目前每輪兩人、兩折 |
| `train_activity_holdout.m` | 排序 15 份後以 seed 0 隨機抽 1 次，目前為 subject47_trial03；其餘 14 次訓練 | 14 次試驗按完整試驗固定分成三折 |

Holdout 是三位受試者的 15 次試驗，不是 15 位受試者；同一人的其他試驗可出現在訓練集，不能將此成效當成新使用者辨識能力。
兩支訓練 script 使用 `clc; close all;`，不清除輸入 table，不自動寫出結果。
少量 local functions 放在各自檔案尾端，不需要額外工具檔或 addpath。
兩支程式皆先檢查所有輸入，無效／空資料、時間倒退、重複 subject/trial 或不足最大候選 WS 時停止並指出原因，不默默跳過而改變分組。

### 兩階段 WS／重疊率搜尋

集中設定如下；Holdout 對應名稱有 `holdout_` 前綴。

```matlab
NominalFs = 60;
CoarseWS = [60 90 120 150 180];
OverlapRatios = [0 0.50 0.75];
FineStep = 15;
RandomSeed = 0;
ShowDiagnosticPlots = true;
```

1. 分組先固定，最外層測試不送入候選特徵、RF 訓練或驗證。
2. RF 測試所有粗搜尋 WS／重疊率組合，將各內部驗證混淆矩陣加總後計算 Accuracy。
3. 在最佳粗搜尋 WS 前後各 15 點細搜，限制在粗搜尋範圍內，搭配所有重疊率；相同 WS／SP 不重算。
4. 選定設定依序比較：Accuracy 較高、macro F1 較高、WS 較小、要求重疊率較低。
5. 六種分類器共用這組設定，以完整外層訓練資料重訓，最後才評估保留資料。

`SP=max(1,round(WS*(1-overlap)))`，所以奇數 WS 不一定能恰好 50% 重疊。
例如 WS=165、SP=83，實際重疊率為 `1-83/165`，約 49.70%。
表格保留要求及實際重疊率、名目視窗秒數／步進秒數；實際取樣率在 training_summary 的 effective_hz。
每次試驗各自切完整視窗，不跨試驗；原始資料不重新取樣或修改。
最佳 WS 落在搜尋邊界時提出提醒，不自動無限擴大範圍。
曲線只畫**內部驗證** Accuracy，圓點為 coarse、三角形為 fine、星號為選定點。

### 64 個特徵與六個模型

在局部資料逐樣本計算 `Racc=sqrt(ax.^2+ay.^2+az.^2)`、`Rav=sqrt(gx.^2+gy.^2+gz.^2)`，再獨立切窗。
訊號順序為 ax、ay、az、gx、gy、gz、Racc、Rav；每個訊號依序 mean、std、var、max、min、range、kurtosis、skewness。
**共 64 特徵，第 65 欄 GT 使用 mode，同票取最小類別。** 原始標籤 table 仍是 11 欄，不新增合成訊號欄位。

| 欄位 | 內容 |
| --- | --- |
| 1–48 | 六原始軸，每軸八統計 |
| 49–56 | Racc 的八統計（m/s²） |
| 57–64 | Rav 的八統計（deg/s） |
| 65 | activity_id 的 mode GT |

`feature_names`／`holdout_feature_names` 提供逐欄名稱。`std`／`var` 使用樣本預設，
`kurtosis(x,1)` 為 Pearson 峰度（不減 3），`skewness(x,1)` 不做偏誤校正。
常數視窗的峰度與偏度以 0 代替，記錄於 feature_warnings／holdout_feature_warnings；其他非有限特徵直接報錯。
原有六種統計仍可按名稱取得，但欄位順序因加入 var、峰度及偏度而改變。
`gt_purity`、`gt_transitions` 僅作診斷，不加入模型輸入，不據此刪除測試資料。

| 模型名稱 | 固定設定 |
| --- | --- |
| RF | fitcensemble Bag，100 棵樹，每個分裂隨機考慮 6 特徵，MinLeafSize=1，允許深樹 |
| AdaBoost | AdaBoostM2，100 輪，LearnRate=0.1，基底樹 MaxNumSplits=20；須至少三種類別 |
| DT | fitctree，沿用原本設定 |
| NB | fitcnb，沿用原本設定 |
| SVM | fitcecoc、二次多項式 templateSVM、Standardize=true、預設 one-versus-one |
| XGBoost | Python XGBClassifier 預設超參數；固定 seed、CPU、n_jobs=1；MATLAB 匯入後預測 |

本次只搜尋 WS／重疊率，不另外調分類器超參數。SVM 標準化只用訓練資料；XGBoost 不使用最後測試集 early stopping。
內部與最後訓練的亂數種子由 RandomSeed、outer_fold、inner_fold／模型順序固定決定。
每個模型保留時間紀錄；fit_seconds、predict_seconds 為分類器訓練與視窗推論，不含特徵擷取；sample_evaluation_seconds 包含離線回填與錯誤區段／指標計算。
Accuracy 與 macro 指標為 0–1，乘 100 即百分比；零分母為 NaN，macro 平均忽略 NaN。
**90% 是研究目標，不保證達成；不可反覆依外層測試結果選參數後宣稱獨立測試成效。**

### Workspace 對照

| LOSO 變數 | Holdout 變數 | 內容 |
| --- | --- | --- |
| survey_results | holdout_survey_results | 每個候選的階段、WS／SP、要求／實際重疊率、驗證 Accuracy／F1、耗時、混淆矩陣、inner_details |
| selected_settings | holdout_selected_settings | 選定設定、驗證指標、邊界提醒與選用原因；accuracy 是驗證值，不是最後測試值 |
| validation_split | holdout_validation_split | 每次試驗的外層與內部分組；inner_fold=0 表示外層測試 |
| models | holdout_models | RF、AdaBoost、DT、NB、SVM、XGBoost；LOSO 為 fold×model，Holdout 為 1×model |
| window_predictions | holdout_window_predictions | 外層測試視窗 GT 與六種模型預測 |
| sample_predictions／prediction_subjectXX_trialYY | holdout_prediction | 外層測試逐樣本 GT 與預測；保留 sequence、Unix 秒 |
| window_metrics／sample_metrics | holdout_window_metrics／holdout_sample_metrics | 各輪及整體 Accuracy、macro Sensitivity／Recall、Precision、F1 |
| window_per_class／sample_per_class | holdout_window_per_class／holdout_sample_per_class | 各類指標 |
| WindowConfusionMatrix／SampleConfusionMatrix | holdout_window_confusion／holdout_sample_confusion | 類別固定 0–8，行為 GT、欄為 Prediction；最後一維為模型 |
| WindowOverallConfusionMatrix／SampleOverallConfusionMatrix | 同上 | LOSO 先加總各折矩陣，再算 pooled 指標 |
| error_segments | holdout_error_segments | 每個模型、試驗、評估層級的連續錯誤區段 |
| model_timing | holdout_model_timing | 最後訓練／推論、逐樣本評估、Python 訓練／推論、匯入耗時與 parity 差異數 |
| feature_warnings | holdout_feature_warnings | 選定設定下的常數視窗、訊號與替代值紀錄 |
| xgboost_environment | holdout_xgboost_environment | Python 執行檔與實際套件版本 |

`survey_results.inner_details` 可展開查看每折 train_trials、validation_trials、視窗數、混淆矩陣及固定種子。
Holdout 仍保留 holdout_split、holdout_test_name、holdout_train_mask、holdout_test_mask、holdout_FT_GT、holdout_window_index。
Holdout 只清除舊 holdout_*，保留原 LOSO 的特徵、模型與指標。

**LOSO 特徵表的意義已調整**：每個外層 fold 可選到不同 WS／SP，不能假設全部視窗都用單一設定。

- `fold_features{fold}`：該輪完整 FT_GT、window_index、is_train、is_test、WS、SP。
- `FT_GT`、`window_index`：合併各輪的**外層測試**視窗，與 window_predictions 逐列一致。
- `FT_GT_subjectXX_trialYY`：此試驗作為外層測試時的特徵。
- `window_index` 包含 outer_fold、WS、SP、起訖樣本／Unix 秒、gt_purity、gt_transitions。
- `data_traintest_matrix` 保留合併外層測試視窗的 subject 分組；若需取得某輪訓練特徵，請用 fold_features。

### 圖形與錯誤區段

ShowDiagnosticPlots=true 時，每個外層測試試驗兩個 Figure，每頁三模型，各模型各有兩個子圖：

- Window CM input：送入視窗混淆矩陣的 GT 與 Prediction，橫軸是視窗起點相對秒數。
- Offline sample CM input：送入逐樣本混淆矩陣的 GT 與回填 Prediction。

紅點及淡紅底標示錯誤與連續錯誤區段；可縮放、平移。
圖中線的 Tag 是 CM_GT／CM_Prediction，UserData 記錄模型、試驗及評估層級，便於核對。
error_segments 的 start_index／end_index 指該試驗送入混淆矩陣的序列位置，error_count 是錯誤位置數。
start_row／end_row 是原始保留 table 的覆蓋範圍；視窗層級的起訖時間是錯誤視窗的起點時間，不是假設連續動作持續時間。

逐樣本回填採後窗覆蓋重疊區，最後不足完整視窗的尾段沿用最後預測，屬離線評估。
本次不平滑預測、不更改 GT，也不依外層測試錯誤建立後處理規則。

## 手機交換限制

目前 iPhone Research 版仍是 KNN、WS=100／SP=50，**未同步更新為本次六模型／64 特徵**。
train_activity.m 保留 ExportPhonePackage／ImportPhoneResult 旗標；任一設為 true，或設定 ACTIVITY_PHONE_EXPORT／ACTIVITY_PHONE_IMPORT，會在訓練前以 activity:PhoneCompatibility 停止。
不會將新分類器或視窗結果偽裝成舊 KNN 契約，也不會寫出錯誤交換檔。
過去 KNN 的兩端比對結果只適用當時版本，不能套用到本次新模型。

## 講義與測試

主要依據第 9 章與 `/Users/lin/Documents/MATLAB/PAMAP2.m` 的視窗、mode GT、分組評估流程；八統計對照 FallAllD.m，SVM 對照 humanActivityRecognitionUsingSmartphones.m；三份原始程式不修改。
第 8 章補充合成訊號與特徵，第 7 章補充 Ground Truth／分類評估。
本次 RF、AdaBoost、巢狀搜尋與錯誤診斷是專案延伸，不宣稱為講義原本程式。

```matlab
results = runtests('/Users/lin/smoking-recognition/matlab/tests');
assertSuccess(results);
```

測試使用暫存資料與 script 副本，驗證候選搜尋、分組不洩漏、特徵、六模型、NaN／macro 指標、回填及圖形資料與混淆矩陣一致。
小資料測試縮減候選及樹數以節省執行時間；真實 15 試驗另以完整預設 100 棵／輪執行。
測試會清除 base Workspace 並關閉 Figure；原始輸入檔案不修改。

## XGBoost 環境與官方流程

使用 MATLAB R2026a+、相容的 Python 與 XGBoost 3.1.x。
本機已建立 `/Users/lin/.venvs/smoking-matlab/bin/python`（Python 3.12），兩支程式開頭的 PythonExecutable 預設指向此使用者環境。
若換電腦，先建立相容的 Python 環境，安裝套件，再修改該行；設為 `""` 可使用既有 pyenv。

```sh
/path/to/python3.12 -m venv ~/.venvs/smoking-matlab
~/.venvs/smoking-matlab/bin/python -m pip install -r /Users/lin/smoking-recognition/matlab/requirements-xgboost.txt
```

已固定 XGBoost 3.1.0、NumPy 2.2.6、scikit-learn 1.7.2、SciPy 1.16.3，避免新版 scikit-learn 與 XGBoost 3.1 的介面不相容。
macOS 的 XGBoost 需要 OpenMP；一般可用 `brew install libomp`。
本機 Homebrew 屬於另一個帳號，未更改其權限；本次在個人的 venv 連結已安裝 MATLAB 的 libomp，並只調整 venv 中 XGBoost 的搜尋路徑。
若重新安裝此 venv 的 XGBoost，需重新處理 OpenMP 依賴。

程式在訓練前檢查依賴；Python 已載入其他環境時會提示重新啟動 MATLAB，不自動終止使用中的 Python。
採 CPU 與單執行緒；只設定亂數種子／執行裝置，其餘使用 XGBClassifier 預設，不根據測試結果選超參數。
訓練類別映射為連續編碼，匯入後還原成原始活動 ID，故訓練缺少部分類別也不會混淆 ID。

XGBoost 的 models cell 是 struct：Learner 為 MATLAB CompactClassificationXGBoost、ClassNames 為活動 ID 映射、PythonModel 供兩端預測核對；其他五模型仍是 MATLAB 原生物件。
MATLAB 預測會與 Python 原模型逐筆核對；不一致時以 activity:XGBoostParity 停止。
model_timing 的 predict_seconds 僅計 MATLAB 推論；python_predict_seconds 另列，python_mismatches 應為 0。
import_seconds 包括暫存 JSON 序列化及匯入；fit_seconds 包含該模型的整體建立流程。

參考：[MathWorks XGBoost 匯入與支援範圍](https://www.mathworks.com/help/stats/importmodelfromxgboost.html)、
[fitcecoc](https://www.mathworks.com/help/stats/fitcecoc.html)、
[Python 相容版本](https://www.mathworks.com/support/requirements/python-compatibility.html)。

Holdout 每次只抽一次：`rng(holdout_RandomSeed,'twister'); holdout_test_index=randi(15);`。
seed 預設 0，可重現；改 seed 可換試驗。抽選先於搜尋，全部六模型使用同一份完整測試試驗。

## 2026-12-10：64 特徵／六模型真實資料驗證

本次使用當下的 15 份 CSV 與已修訂 KVA，不與過去不同檔案版本的成績直接比較。
整理前後 15 個標籤 table、keyframe_times、sync_summary（共 17 個變數）完全一致；
CSV、KVA、三份參考程式與 Xcode scheme 的 SHA-256 均未改變。
15 次皆成功產生資料；subject30_trial01 仍有一個活動邊界略超出感測範圍，未強制修正。
同步峰仍是演算法候選，並非新增影片驗證。

### 內部驗證選定設定

| 最後測試 | WS | SP | 實際重疊率 | RF 驗證 Accuracy | RF 驗證 macro F1 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Holdout：subject47_trial03 | 90 | 23 | 74.44% | 86.75% | 70.73% |
| LOSO：subject01 | 180 | 180 | 0.00% | 52.75% | 36.48% |
| LOSO：subject30 | 180 | 180 | 0.00% | 45.83% | 35.53% |
| LOSO：subject47 | 105 | 26 | 75.24% | 29.81% | 31.53% |

LOSO 保留 subject01、subject30 的最佳 WS=180 位於搜尋上界，程式已提醒範圍可能不足；未依最後測試成績擴大範圍。

### 最後測試 Accuracy

| 模型 | Holdout 視窗 | Holdout 逐樣本 | LOSO pooled 視窗 | LOSO pooled 逐樣本 |
| --- | ---: | ---: | ---: | ---: |
| RF | 92.87% | 88.45% | 40.63% | 53.21% |
| AdaBoost | 85.89% | 83.13% | 43.78% | 44.05% |
| DT | 85.89% | 83.79% | 25.69% | 23.87% |
| NB | 74.36% | 71.89% | 68.32% | 60.56% |
| SVM | 89.38% | 88.20% | 36.31% | 37.11% |
| XGBoost | 92.56% | 89.53% | 38.80% | 49.20% |

### 最後測試 macro F1

| 模型 | Holdout 視窗 | Holdout 逐樣本 | LOSO pooled 視窗 | LOSO pooled 逐樣本 |
| --- | ---: | ---: | ---: | ---: |
| RF | 81.46% | 72.01% | 44.91% | 39.64% |
| AdaBoost | 51.32% | 49.00% | 36.50% | 32.01% |
| DT | 59.66% | 56.50% | 28.61% | 21.42% |
| NB | 50.88% | 46.88% | 43.02% | 39.20% |
| SVM | 76.71% | 70.20% | 38.98% | 32.57% |
| XGBoost | 79.14% | 72.14% | 46.75% | 41.72% |

### 各 LOSO 測試受試者 Accuracy

每格為「視窗／逐樣本」，不是內部驗證值。

| 模型 | subject01 | subject30 | subject47 |
| --- | ---: | ---: | ---: |
| RF | 72.87%／71.68% | 66.67%／61.74% | 33.74%／30.60% |
| AdaBoost | 35.90%／34.53% | 66.04%／60.75% | 42.38%／39.97% |
| DT | 22.07%／21.35% | 29.87%／26.69% | 25.70%／23.98% |
| NB | 63.30%／61.52% | 53.77%／49.76% | 70.52%／67.76% |
| SVM | 25.00%／25.18% | 61.32%／57.61% | 35.06%／32.33% |
| XGBoost | 62.77%／60.50% | 66.67%／61.81% | 32.76%／29.85% |

### 最後模型耗時（秒）

每格為「建立模型／MATLAB 視窗推論」，不含特徵擷取、搜尋或圖形；XGBoost 建立包含 Python 訓練及 JSON 匯入。
這是 Mac 上的一次量測，包含並行開發驗證負載與首次載入成本，不是手機效能基準。

| 模型 | Holdout | LOSO subject01 | LOSO subject30 | LOSO subject47 |
| --- | ---: | ---: | ---: | ---: |
| RF | 0.990／0.075 | 0.278／0.038 | 0.150／0.022 | 0.576／0.052 |
| AdaBoost | 2.251／0.042 | 0.389／0.034 | 0.458／0.030 | 1.143／0.033 |
| DT | 0.104／0.008 | 0.036／0.005 | 0.026／0.005 | 0.033／0.003 |
| NB | 0.080／0.022 | 0.070／0.017 | 0.044／0.010 | 0.029／0.011 |
| SVM | 1.820／0.066 | 0.266／0.047 | 0.245／0.057 | 0.410／0.031 |
| XGBoost | 3.700／0.166 | 2.383／0.105 | 0.390／0.072 | 1.087／0.085 |

Holdout 共 659 個測試視窗、15226 個測試樣本；LOSO 共 3655 個外層測試視窗、203274 個樣本。
所有四次外層測試的 XGBoost Python／MATLAB 預測差異皆為 **0**。
本次真實資料在選定設定下沒有常數視窗替代紀錄；測試另涵蓋此情境。
13 項 MATLAB 測試通過，包含輸入保留、64 特徵、三折／LOSO 分組、六模型、缺少類別映射、混淆矩陣、回填與疊圖序列。
開發時另外檢查 Holdout 六張圖及 LOSO 搜尋曲線／代表性診斷圖；驗證快照只存於系統暫存目錄，script 不保存結果。

Holdout 的 RF 視窗 Accuracy 已超過 90%，但逐樣本與未見受試者 LOSO 尚未達到此目標。
完整 Precision／Recall／F1、各類指標、混淆矩陣與時間仍可在 Workspace 查看；不依這些最後測試錯誤新增後處理。
