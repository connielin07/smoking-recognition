%% 1. 先 Run label_activity_data.m，再 Run 本檔（單次試驗 holdout）
% 對照 train_activity.m 與第 9 章：100 筆切窗、36 特徵、mode GT。
% 這是 15 次試驗抽 1 次測試，不是 15 位受試者，也不是 LOSO。
% 同一人的其他試驗可進入訓練集；結果只供試驗層級流程檢查。
clc;
close all;
clear holdout_*;                  % 只清除上次 holdout 結果，保留原本 LOSO 與輸入

holdout_RandomSeed = 0;            % 固定種子可重現；修改此數字可換一次抽樣
holdout_WS = 100;
holdout_SP = 50;
holdout_class_order = 0:8;
holdout_model_names = ["KNN","DT","NB"];
holdout_axis_names = ["ax_m_s2","ay_m_s2","az_m_s2","gx_deg_s","gy_deg_s","gz_deg_s"];
holdout_feature_types = ["mean","std","max","min","range","var"];
validateattributes(holdout_RandomSeed,{'double'},{'scalar','integer','nonnegative','<=',2^32-1});
validateattributes(holdout_WS,{'double'},{'scalar','integer','>=',2});
validateattributes(holdout_SP,{'double'},{'scalar','integer','positive','<=',holdout_WS});
if isempty(ver('stats'))
    error('holdout:Toolbox','訓練需要 Statistics and Machine Learning Toolbox。');
end

%% 2. 收集 15 個已標註 table；先全部檢查，不跳過失敗試驗
holdout_names = string(who);
holdout_names = holdout_names(~cellfun(@isempty,regexp(cellstr(holdout_names),'^subject\d+_trial\d+$','once')));
holdout_names = sort(holdout_names);
if length(holdout_names)~=15
    error('holdout:TrialCount','本實驗須有 15 份試驗 table，目前有 %d 份。請先 Run labeling 並確認資料。',length(holdout_names));
end
holdout_data = cell(15,1);
holdout_split = table('Size',[15 7], ...
    'VariableTypes',{'double','double','string','double','double','double','logical'}, ...
    'VariableNames',{'subject','trial','workspace_name','samples','effective_hz','windows','is_test'});
for i=1:15
    name=holdout_names(i);
    data=eval(char(name));         % 名稱僅由上面的 subject/trial 數字格式產生
    try
        validateHoldoutTrial(data,holdout_axis_names,holdout_WS);
    catch exception
        error('holdout:InvalidTrial','%s：%s',name,exception.message);
    end
    numbers=regexp(name,'^subject(\d+)_trial(\d+)$','tokens','once');
    subject=str2double(numbers{1}); trial=str2double(numbers{2});
    if any(holdout_split.subject(1:i-1)==subject & holdout_split.trial(1:i-1)==trial)
        error('holdout:DuplicateTrial','受試者 %d 試驗 %d 的 table 重複（請檢查前置零命名）。',subject,trial);
    end
    holdout_data{i}=data;
    holdout_split(i,:)=table(subject,trial,name,height(data), ...
        (height(data)-1)/(data.timestamp_unix_s(end)-data.timestamp_unix_s(1)), ...
        floor((height(data)-holdout_WS)/holdout_SP)+1,false, ...
        'VariableNames',holdout_split.Properties.VariableNames);
end

%% 3. 隨機抽一份完整試驗測試；其餘 14 份訓練，只跑一輪
rng(holdout_RandomSeed,'twister');
holdout_test_index = randi(15);
holdout_split.is_test(holdout_test_index)=true;
holdout_test_name = holdout_names(holdout_test_index);
fprintf('RandomSeed=%d：測試 %s，其餘 14 次試驗訓練。\n',holdout_RandomSeed,holdout_test_name);

%% 4. 各試驗獨立切窗，欄位依軸向排列，每軸六種統計特徵
holdout_FT_GT = [];
holdout_window_index = table('Size',[0 6], ...
    'VariableTypes',{'double','double','double','string','double','double'}, ...
    'VariableNames',{'subject','trial','trial_index','workspace_name','start_row','end_row'});
holdout_feature_names = strings(1,36);
for k=1:6
    for f=1:6
        holdout_feature_names((k-1)*6+f)=holdout_axis_names(k)+"_"+holdout_feature_types(f);
    end
end
for i=1:15
    data=holdout_data{i};
    NumofWindow=holdout_split.windows(i);
    trial_features=zeros(NumofWindow,37);
    for w=1:NumofWindow
        interval=1+(w-1)*holdout_SP : holdout_WS+(w-1)*holdout_SP;
        for k=1:6
            values=data{interval,char(holdout_axis_names(k))};
            trial_features(w,1+(k-1)*6)=mean(values);
            trial_features(w,2+(k-1)*6)=std(values);
            trial_features(w,3+(k-1)*6)=max(values);
            trial_features(w,4+(k-1)*6)=min(values);
            trial_features(w,5+(k-1)*6)=range(values);
            trial_features(w,6+(k-1)*6)=var(values);
        end
        trial_features(w,37)=mode(data.activity_id(interval));
    end
    holdout_FT_GT=[holdout_FT_GT;trial_features]; %#ok<AGROW>
    start_rows=(1+(0:NumofWindow-1)*holdout_SP)';
    holdout_window_index=[holdout_window_index;table( ...
        repmat(holdout_split.subject(i),NumofWindow,1),repmat(holdout_split.trial(i),NumofWindow,1), ...
        repmat(i,NumofWindow,1),repmat(holdout_names(i),NumofWindow,1),start_rows, ...
        start_rows+holdout_WS-1,'VariableNames',holdout_window_index.Properties.VariableNames)]; %#ok<AGROW>
end

%% 5. 用 14 份資料訓練三個模型；標準化只用訓練資料
holdout_test_mask = holdout_window_index.trial_index==holdout_test_index;
holdout_train_mask = ~holdout_test_mask;
holdout_train_FT_GT = holdout_FT_GT(holdout_train_mask,:);
holdout_test_FT_GT = holdout_FT_GT(holdout_test_mask,:);
if size(holdout_train_FT_GT,1)<3 || numel(unique(holdout_train_FT_GT(:,37)))<2
    error('holdout:TrainingClasses','訓練集須有至少三個視窗及兩種活動。');
end
holdout_models=cell(1,3);
holdout_models{1}=fitcknn(holdout_train_FT_GT(:,1:36),holdout_train_FT_GT(:,37), ...
    'NumNeighbors',3,'Standardize',true,'Distance','euclidean', ...
    'DistanceWeight','equal','NSMethod','exhaustive','IncludeTies',false,'BreakTies','smallest');
holdout_models{2}=fitctree(holdout_train_FT_GT(:,1:36),holdout_train_FT_GT(:,37));
holdout_models{3}=fitcnb(holdout_train_FT_GT(:,1:36),holdout_train_FT_GT(:,37));

%% 6. 測試視窗預測與逐樣本回填（只評估抽到的一次試驗）
holdout_window_predictions=holdout_window_index(holdout_test_mask,:);
holdout_window_predictions.activity_id=holdout_test_FT_GT(:,37);
holdout_prediction=holdout_data{holdout_test_index}(:,{'sequence','timestamp_unix_s','activity_id'});
holdout_window_confusion=zeros(9,9,3);
holdout_sample_confusion=zeros(9,9,3);
holdout_window_metrics=table(); holdout_sample_metrics=table();
holdout_window_per_class=table(); holdout_sample_per_class=table();
for m=1:3
    model=holdout_models{m};
    if m==1
        [~,scores]=predict(model,holdout_test_FT_GT(:,1:36));
        % 和原程式相同：忽略權重正規化的浮點誤差，平手取最小類別。
        tied=scores>=max(scores,[],2)-1e-12;
        [~,first]=max(tied,[],2);
        predicted=model.ClassNames(first);
    else
        predicted=predict(model,holdout_test_FT_GT(:,1:36));
    end
    holdout_window_predictions.(holdout_model_names(m))=predicted;
    sample_prediction=NaN(height(holdout_prediction),1);
    for w=1:height(holdout_window_predictions)
        interval=holdout_window_predictions.start_row(w):holdout_window_predictions.end_row(w);
        sample_prediction(interval)=predicted(w);   % 後窗覆蓋重疊區
    end
    last_row=holdout_window_predictions.end_row(end);
    sample_prediction(last_row+1:end)=predicted(end); % 尾段沿用最後預測
    holdout_prediction.(holdout_model_names(m))=sample_prediction;
    C=confusionmat(holdout_window_predictions.activity_id,predicted,'Order',holdout_class_order);
    holdout_window_confusion(:,:,m)=C;
    [metric,per_class]=holdoutScores(C,holdout_model_names(m));
    holdout_window_metrics=[holdout_window_metrics;metric]; %#ok<AGROW>
    holdout_window_per_class=[holdout_window_per_class;per_class]; %#ok<AGROW>
    C=confusionmat(holdout_prediction.activity_id,sample_prediction,'Order',holdout_class_order);
    holdout_sample_confusion(:,:,m)=C;
    [metric,per_class]=holdoutScores(C,holdout_model_names(m));
    holdout_sample_metrics=[holdout_sample_metrics;metric]; %#ok<AGROW>
    holdout_sample_per_class=[holdout_sample_per_class;per_class]; %#ok<AGROW>
end

%% 7. GT／Prediction 方波、混淆矩陣與 Accuracy 比較，只顯示不存檔
figure('Name',char("Holdout GT / Prediction: "+holdout_test_name),'NumberTitle','off');
seconds=holdout_prediction.timestamp_unix_s-holdout_prediction.timestamp_unix_s(1);
for m=1:3
    subplot(3,1,m);
    stairs(seconds,holdout_prediction.activity_id,'k'); hold on;
    stairs(seconds,holdout_prediction.(holdout_model_names(m))); grid on;
    ylim([-.5 8.5]); yticks(0:8); xlabel('Seconds'); ylabel('Activity ID');
    title(holdout_model_names(m)); legend('GT','Prediction');
end
figure('Name','Holdout confusion matrices','NumberTitle','off');
for m=1:3
    for kind=1:2
        subplot(2,3,(kind-1)*3+m);
        if kind==1, C=holdout_window_confusion(:,:,m); else, C=holdout_sample_confusion(:,:,m); end
        imagesc(0:8,0:8,C); axis square; colorbar; xticks(0:8); yticks(0:8);
        xlabel('Prediction'); ylabel('GT');
        scope=["Window","Offline sample"];
        title(scope(kind)+" / "+holdout_model_names(m));
    end
end
figure('Name','Holdout model accuracy','NumberTitle','off');
bar([holdout_window_metrics.accuracy holdout_sample_metrics.accuracy]); grid on; ylim([0 1]);
xticks(1:3); xticklabels(holdout_model_names); ylabel('Accuracy');
legend('Window','Offline sample','Location','best'); title(holdout_test_name,'Interpreter','none');
disp(holdout_split);
disp(holdout_window_metrics); disp(holdout_sample_metrics);
fprintf('以上為單次試驗 holdout，不是未見受試者評估；不使用準確率單獨證明程式正確。\n');

%% 小函式：輸入驗證與指標，訓練主流程在上方
function validateHoldoutTrial(data,axes,WS)
required=["session_id","sequence","timestamp_unix_s","watch_uptime_s",axes,"activity_id"];
if ~istable(data) || ~isequal(string(data.Properties.VariableNames),required)
    error('holdout:Schema','輸入須為 labeling 產生的 11 欄 table。');
end
if height(data)<WS
    error('holdout:ShortTrial','試驗須至少有 %d 筆資料，目前 %d 筆。',WS,height(data));
end
values=data{:,2:11};
if ~isnumeric(values) || any(~isfinite(values),'all') || ...
        any(~ismember(data.activity_id,0:8)) || any(diff(data.timestamp_unix_s)<=0) || ...
        any(diff(data.sequence)<=0) || any(diff(data.watch_uptime_s)<=0) || ...
        any(mod(data.sequence,1)~=0) || any(ismissing(data.session_id)) || ...
        numel(unique(data.session_id))~=1
    error('holdout:Data','標籤、數值、時間順序或 session_id 不正確。');
end
end

function [metric,per_class]=holdoutScores(C,model)
recall=diag(C)./sum(C,2); precision=diag(C)./sum(C,1)';
f1=2*diag(C)./(sum(C,2)+sum(C,1)');
metric=table(model,sum(diag(C))/sum(C,'all'),mean(precision,'omitnan'), ...
    mean(recall,'omitnan'),mean(f1,'omitnan'), ...
    'VariableNames',{'model','accuracy','macro_precision','macro_recall','macro_f1'});
per_class=table(repmat(model,9,1),(0:8)',precision,recall,f1, ...
    'VariableNames',{'model','activity_id','precision','recall','f1'});
end
