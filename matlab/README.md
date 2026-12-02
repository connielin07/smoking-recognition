# MATLAB：先標籤，再訓練

依序在 MATLAB 開啟並按 **Run**：

1. **`label_activity_data.m`**：三人 KVA 平均、同步、裁切與活動標籤。
2. **`train_activity.m`**：利用 Workspace 的標籤 table 切窗、擷取特徵、訓練與評估。

另外提供 `train_activity_holdout.m`，用於 15 次試驗隨機抽 1 次測試的單次流程檢查（見下方說明）。

原本兩支都是 script。不需要 `addpath`、函式參數或載入中間檔案；預設不寫出 CSV、MAT、PNG、模型或報告檔案。結果留在 Workspace，圖形開在 Figure；手機資料交換需手動啟用。

主要對照 `/Users/lin/Documents/MATLAB/PAMAP2.m` 與第 9 份講義，採 `%%` 分段、`for` 迴圈、基本索引及中文註解。原始 PAMAP2.m 不修改。少量小函式只處理 XML、資料驗證、找峰及指標，主流程直接寫在 script。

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

## 第二步：train_activity.m

開頭只有 `clc; close all;`，不清除 labeling 的輸入。會關閉同步圖形，再於訓練後顯示模型比較圖。重跑時清除先前訓練產物並重新計算，輸入 table 保持不變。

### 視窗與特徵（對照 PAMAP2.m）

```matlab
WS = 100;
SP = 50;
NumofWindow = floor((height(data)-WS)/SP)+1;
interval = 1+(w-1)*SP : WS+(w-1)*SP;
```

每次試驗各自切完整視窗，不跨 CSV 邊界。實際整段取樣率為 `(樣本數-1)/(最後時間-第一時間)`，記錄在 training_summary；不只用時間間隔中位數推定頻率，也不重新取樣。名目 60 Hz 下 WS=100 約 1.67 秒，SP=50 約 0.83 秒。

每個視窗六軸各取 `mean, std, max, min, range, var` 六種特徵，依「第一軸六種、第二軸六種……」排列，共 36 欄。第 37 欄 Ground Truth 是 `mode(activity_id)`；同票時採 MATLAB mode 的較小值。

- `FT_GT_subjectXX_trialYY`：每次試驗的 37 欄數值矩陣。
- `FT_GT`：全部有效視窗合併，36 特徵＋GT。
- `feature_names`：36 個特徵的欄位意義。
- `window_index`：每個視窗的 subject、trial、來源 table、原始 table 內的起訖列號。
- `data_traintest_matrix`：視窗的 subject 分組向量，對照 PAMAP2.m。
- `training_summary`：每次試驗樣本數、實際 Hz、視窗數、跳過或錯誤原因。空資料或不足 100 筆跳過，無效資料不納入。

### Leave-one-subject-out 與模型

目前三位受試者，各輪兩人訓練、一人測試，共三輪。所有同受試者的試驗在同一側，不隨機分散到訓練及測試。

- KNN：`fitcknn(...,'NumNeighbors',3,'Standardize',true)`，標準化只由該折訓練資料估計。
- DT：`fitctree`。
- NB：`fitcnb`。

需要 Statistics and Machine Learning Toolbox。全部保留活動 0–8，不用測試受試者挑參數。`models{fold,model}` 保存每輪模型，`subject_ids` 定義 fold 順序，`model_names=["KNN","DT","NB"]` 定義模型順序。`training_class_counts` 顯示每折訓練資料各類的視窗數。固定 `rng(0,'twister')` 以便重跑。

### 視窗與逐樣本評估

- `window_predictions`：每個視窗的真實標籤及三種模型預測。
- `prediction_subjectXX_trialYY`：每次試驗的 sequence、Unix 時間、真實標籤及三種模型的逐樣本預測；`sample_predictions` cell 依 trial_names 的排序保存同一批結果。
- 逐樣本回填在各試驗內從前往後處理，後一視窗覆蓋重疊處；最後不足一窗的尾段沿用最後一個視窗預測。不把這個離線回填評估當成即時辨識表現。
- `WindowConfusionMatrix(:,:,fold,model)`、`SampleConfusionMatrix(:,:,fold,model)`：每輪 9×9 矩陣；行是真實、列是預測，順序 `class_order=0:8`。
- `WindowOverallConfusionMatrix(:,:,model)`、`SampleOverallConfusionMatrix(:,:,model)`：各折矩陣加總後的整體結果。
- `window_metrics`、`sample_metrics`：scope=subject 或 overall，包含 Accuracy、macro Sensitivity／Recall、macro Precision、macro F1。
- `window_per_class`、`sample_per_class`：每個活動的 Sensitivity／Recall、Precision、F1。分母為 0 時保留 NaN，macro 平均忽略 NaN。

Accuracy 介於 0 和 1，乘 100 即百分比。Figure 比較各模型的受試者及整體 Accuracy，並顯示混淆矩陣與各試驗 GT／Prediction 方波疊圖。這是三位受試者的初始基準，並不等於已驗證的日常抽菸辨識能力。

## 講義參考與檔案行為

| 來源 | 採用內容 |
| --- | --- |
| `/Users/lin/Documents/MATLAB/PAMAP2.m` | 分段 for 迴圈、視窗索引、六種特徵、mode GT、受試者驗證及重疊／尾段回填。原檔不修改。 |
| `/Users/lin/Downloads/9-Activity Recognition.pdf`（主要） | clc/clear/close all、時間與標籤、視窗化、受試者分組、KNN／DT／NB 與兩種評估。CSV 含文字欄，所以用 readtable 而非純數字 load。 |
| `/Users/lin/Downloads/8-Fall Detection.pdf` | 三軸合成加速度與角速度、統計特徵概念。不加入跌倒分類。 |
| `/Users/lin/Downloads/7-Overview of Activity Recognition.pdf` | Feature Table 與 Ground Truth、分類與指標及 figure/plot。 |

兩支程式都不建立或讀取 `output/`，舊輸出不自動刪除。關閉 MATLAB 後 Workspace 不會自動保存，需要時自行保存，或重跑兩支程式。

## 選用開發測試

平常不必執行 tests。測試使用暫存資料與副本，驗證版本配對、找峰、標籤、Workspace、不寫檔、特徵、受試者分組及預測回填。測試會清除 base Workspace 並關閉 Figure。

```matlab
results = runtests('/Users/lin/smoking-recognition/matlab/tests');
assertSuccess(results);
```

## iPhone Research 訓練與比對

`train_activity.m` 開頭提供 `ExportPhonePackage=false`、`ImportPhoneResult=false`、`ShowDiagnosticPlots=true`。
手動匯出時把第一個設為 true，Run 後選擇 JSON 儲存位置，再以 AirDrop／檔案 App 送到 iPhone。
要比較手機結果時，同次執行也開啟匯入，選擇原本的匯出位置與手機 result.json。
`phone_comparison`、`phone_window_metrics`、`phone_sample_metrics` 留在 Workspace。
匯入會核對資料 SHA-256、視窗與 GT、特徵、預測範圍及長度，並重新計算手機指標，不直接信任匯入的準確率。

JSON version 1 包含 UTF-8 payload 及其 SHA-256；payload 為逐試驗的原始 UUID、subject／trial、10 個數值欄、WS／SP、同步警告，以及僅供比對的 MATLAB reference。
CSV／KVA 輸入不修改。手機自行從六軸資料計算特徵、GT、各折標準化及 KNN，不能使用 reference 來訓練。
手機以排序後 subject 進行 LOSO，與 MATLAB 相同。

KNN 明確使用 3 鄰居、Euclidean、equal weights、exhaustive、IncludeTies=false、BreakTies=smallest。
MATLAB 對最高分差不超過 1e-12 的類別視為數值平手、取最小類別，避免內部 class weights 正規化誤差改變三票平手結果。
Swift 使用整數票數，同距離鄰居依訓練列順序選取。這是事先固定的跨平台規則，不是依測試準確率調參。

開發驗證可用 `ACTIVITY_PHONE_EXPORT`／`ACTIVITY_PHONE_IMPORT` 指定路徑；平常不設定即可。
完整手機與 scheme 操作見 [Research 訓練指南](../docs/activity-training.md)。

## 可選：14 次試驗訓練、1 次試驗測試

依序按 Run：`label_activity_data.m` → `train_activity_holdout.m`。
原本 `train_activity.m` 不修改，也不必先執行。這份程式只在 MATLAB 執行，不提供手機交換格式。

目前資料是三位受試者各五次試驗，共 15 次試驗，**不是 15 位受試者**。
新程式先檢查所有 `subjectXX_trialYY` table，須恰好 15 份，每份皆有正確 11 欄、有效標籤／數值、遞增的 sequence 與時間，且至少 100 筆。
缺失、空資料、短試驗、重複 subject/trial 或無效資料會停止並指出原因，不默默跳過而改變 14／1 分組。

```matlab
holdout_RandomSeed = 0;
holdout_WS = 100;
holdout_SP = 50;
```

對排序後的 15 份 table 使用固定種子抽一份完整試驗測試，其餘 14 份訓練，只跑一輪。
同種子可重現相同分組；修改種子可換一次抽樣，但不應反覆挑選最好看的結果當作正式成效。
每次試驗獨立切窗，六軸各計算 mean、std、max、min、range、var；第 37 欄為 mode GT。
使用與原程式相同設定的 KNN、DT、NB。KNN 標準化只用 14 份訓練資料，數值平手取最小類別。

| Workspace 變數 | 內容 |
| --- | --- |
| `holdout_split` | 15 份試驗的 subject、trial、名稱、樣本數、實際 Hz、視窗數與 is_test |
| `holdout_test_name`、`holdout_test_index` | 抽中的測試試驗及排序後編號 |
| `holdout_FT_GT`、`holdout_feature_names` | 全部視窗的 36 特徵＋GT，以及特徵名稱 |
| `holdout_window_index` | 每個視窗的來源試驗與起訖列號 |
| `holdout_train_mask`、`holdout_test_mask` | 訓練／測試視窗分組 |
| `holdout_models` | KNN、DT、NB，順序依 holdout_model_names |
| `holdout_window_predictions` | 只含測試視窗的 GT 與三種模型預測 |
| `holdout_prediction` | 測試試驗每筆原始 sequence、Unix 時間、GT 與三種模型預測 |
| `holdout_window_metrics`、`holdout_sample_metrics` | Accuracy、macro Precision／Recall／F1 |
| `holdout_window_per_class`、`holdout_sample_per_class` | 各類別 Precision／Recall／F1，零分母為 NaN |
| `holdout_window_confusion`、`holdout_sample_confusion` | 9×9×3，類別 0–8，行為 GT、欄為預測 |

逐樣本回填在測試試驗內依時間順序進行，後窗覆蓋重疊處，尾段沿用最後預測，屬離線評估。
三個 Figure 顯示 GT／Prediction 方波、兩種混淆矩陣，以及三個模型的 Accuracy 比較。不自動寫檔。
重跑只清除舊 `holdout_*` 結果，已標註輸入與原本 LOSO 的 `FT_GT`、`models`、評估結果保持不變。

**與 LOSO 的差別**：這裡允許同一人的其他試驗參與訓練，衡量的是保留試驗的表現；
原程式按受試者分組，衡量未參與訓練者的表現。兩者難度不同，不能用準確率差異證明哪份程式正確。
新增測試會檢查分組、特徵、標準化、混淆矩陣與逐樣本回填，作為流程正確性的依據。
