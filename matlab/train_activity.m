%% 1. 先 Run label_activity_data.m，再 Run 本檔（參考第 9 章與 PAMAP2.m）
% 不使用 clear，因為 subjectXX_trialYY 是 labeling 留在 Workspace 的輸入。
% 預設不寫檔；手機資料交換須手動開啟。驗證模型只用訓練受試者建立。
clc;
close all;
% 只清除上次訓練產物，保留 subjectXX_trialYY 與 labeling 摘要。
clear FT_GT_subject* prediction_subject* models WindowConfusionMatrix SampleConfusionMatrix ...
    WindowOverallConfusionMatrix SampleOverallConfusionMatrix window_metrics sample_metrics ...
    window_per_class sample_per_class window_predictions sample_predictions training_class_counts ...
    phone_result phone_comparison phone_window_metrics phone_sample_metrics dataset_id;

% 預設不寫檔；手動匯出／匯入時改為 true。環境變數供實機驗證使用。
ExportPhonePackage = false;
ImportPhoneResult = false;
ShowDiagnosticPlots = true;
phone_export_path = string(getenv('ACTIVITY_PHONE_EXPORT'));
phone_import_path = string(getenv('ACTIVITY_PHONE_IMPORT'));
WS = 100;                         % 每個視窗 100 筆，60 Hz 約 1.67 秒
SP = 50;                          % 每次移動 50 筆，50% 重疊
class_order = 0:8;
model_names = ["KNN","DT","NB"];
axis_names = ["ax_m_s2","ay_m_s2","az_m_s2","gx_deg_s","gy_deg_s","gz_deg_s"];
feature_types = ["mean","std","max","min","range","var"];
validateattributes(WS,{'double'},{'scalar','integer','positive'});
validateattributes(SP,{'double'},{'scalar','integer','positive','<=',WS});
if isempty(ver('stats'))
    error('activity:Toolbox','訓練需要 Statistics and Machine Learning Toolbox。');
end
rng(0,'twister');                 % 決策樹等隨機步驟可重現

%% 2. 收集 labeling 的 table，初始化本次訓練結果
all_names = string(who);
trial_names = strings(0,1);
for i=1:length(all_names)
    if ~isempty(regexp(all_names(i),'^subject\d+_trial\d+$','once'))
        trial_names(end+1,1)=all_names(i); %#ok<SAGROW>
    end
end
trial_names=sort(trial_names);
if isempty(trial_names), error('activity:NoLabels','請先 Run label_activity_data.m。'); end
FT_GT = [];                       % 36 個特徵 + 第 37 欄 Ground Truth
window_index = table('Size',[0 6],'VariableTypes', ...
    {'double','double','double','string','double','double'}, ...
    'VariableNames',{'subject','trial','trial_index','workspace_name','start_row','end_row'});
training_summary = table('Size',[0 8], ...
    'VariableTypes',{'string','double','double','double','double','double','string','string'}, ...
    'VariableNames',{'workspace_name','subject','trial','samples','effective_hz','windows','status','message'});
trial_data = cell(length(trial_names),1);
sample_predictions = cell(length(trial_names),1);
feature_names = strings(1,36);
for k=1:6
    for f=1:6
        feature_names((k-1)*6+f)=axis_names(k)+"_"+feature_types(f);
    end
end

%% 3. 每次試驗獨立切窗，不跨不同 CSV 連接的邊界
for i=1:length(trial_names)
    name=trial_names(i);
    numbers=regexp(name,'^subject(\d+)_trial(\d+)$','tokens','once');
    subject=str2double(numbers{1}); trial=str2double(numbers{2});
    trial_FT_GT=zeros(0,37);
    row=table(name,subject,trial,0,NaN,0,"skipped","", ...
        'VariableNames',training_summary.Properties.VariableNames);
    try
        data=eval(char(name));     % 名稱來自上面受限制的 subject/trial 數字格式
        validateTrial(data,axis_names);
        row.samples=height(data);
        if isempty(data)
            row.message="空 table，跳過。";
        elseif height(data)<WS
            row.message="資料不足一個完整視窗，跳過。";
        else
            row.effective_hz=(height(data)-1)/(data.timestamp_unix_s(end)-data.timestamp_unix_s(1));
            NumofWindow=floor((height(data)-WS)/SP)+1;
            trial_FT_GT=zeros(NumofWindow,37);
            start_rows=1+(0:NumofWindow-1)'*SP;
            for w=1:NumofWindow
                interval=1+(w-1)*SP : WS+(w-1)*SP;
                for k=1:6
                    values=data{interval,char(axis_names(k))};
                    trial_FT_GT(w,1+(k-1)*6)=mean(values);
                    trial_FT_GT(w,2+(k-1)*6)=std(values);
                    trial_FT_GT(w,3+(k-1)*6)=max(values);
                    trial_FT_GT(w,4+(k-1)*6)=min(values);
                    trial_FT_GT(w,5+(k-1)*6)=range(values);
                    trial_FT_GT(w,6+(k-1)*6)=var(values);
                end
                trial_FT_GT(w,37)=mode(data.activity_id(interval));
            end
            trial_data{i}=data;
            sample_predictions{i}=data(:,{'sequence','timestamp_unix_s','activity_id'});
            for m=1:3
                sample_predictions{i}.(model_names(m))=NaN(height(data),1);
            end
            FT_GT=[FT_GT;trial_FT_GT]; %#ok<AGROW>
            window_index=[window_index;table(repmat(subject,NumofWindow,1), ...
                repmat(trial,NumofWindow,1),repmat(i,NumofWindow,1), ...
                repmat(name,NumofWindow,1),start_rows,start_rows+WS-1, ...
                'VariableNames',window_index.Properties.VariableNames)]; %#ok<AGROW>
            row.windows=NumofWindow;
            row.status="success";
            row.message="每次試驗獨立切窗；未重新取樣。";
        end
    catch exception
        row.status="error";
        row.message=string(exception.identifier)+": "+string(exception.message);
    end
    eval(char("FT_GT_"+name+" = trial_FT_GT;"));
    training_summary=[training_summary;row]; %#ok<AGROW>
    fprintf('%s: %s, %d windows\n',name,row.status,row.windows);
end

%% 4. Leave-one-subject-out：目前三人，每輪兩人訓練、一人測試
subject_ids=unique(window_index.subject);
if length(subject_ids)<2
    error('activity:TooFewSubjects','至少須有兩位受試者的完整視窗，請查看 training_summary。');
end
window_predictions=window_index;
window_predictions.activity_id=FT_GT(:,37);
for m=1:3, window_predictions.(model_names(m))=NaN(height(window_index),1); end
models=cell(length(subject_ids),3);
WindowConfusionMatrix=zeros(9,9,length(subject_ids),3);
SampleConfusionMatrix=zeros(9,9,length(subject_ids),3);
training_class_counts=zeros(length(subject_ids),9);
window_metrics=emptyMetrics(); sample_metrics=emptyMetrics();
window_per_class=emptyClassMetrics(); sample_per_class=emptyClassMetrics();

for fold=1:length(subject_ids)
    test_subject=subject_ids(fold);
    test=(window_index.subject==test_subject);
    train=~test;
    FT_GT_train=FT_GT(train,:);
    FT_GT_test=FT_GT(test,:);
    if size(FT_GT_train,1)<3 || length(unique(FT_GT_train(:,37)))<2
        error('activity:TrainingClasses','受試者 %d 的訓練折至少須有三個視窗及兩種活動。',test_subject);
    end
    for c=1:9
        training_class_counts(fold,c)=sum(FT_GT_train(:,37)==class_order(c));
    end
    % Standardize=true 只利用這一折的訓練資料，不使用測試受試者。
    models{fold,1}=fitcknn(FT_GT_train(:,1:36),FT_GT_train(:,37), ...
        'NumNeighbors',3,'Standardize',true,'Distance','euclidean', ...
        'DistanceWeight','equal','NSMethod','exhaustive','IncludeTies',false,'BreakTies','smallest');
    models{fold,2}=fitctree(FT_GT_train(:,1:36),FT_GT_train(:,37));
    models{fold,3}=fitcnb(FT_GT_train(:,1:36),FT_GT_train(:,37));

    for m=1:3
        if m==1
            % 三票平手時，忽略 class weights 正規化造成的浮點誤差。
            [~,scores]=predict(models{fold,m},FT_GT_test(:,1:36));
            tied=scores>=max(scores,[],2)-1e-12;
            [~,first]=max(tied,[],2);
            predicted=models{fold,m}.ClassNames(first);
        else
            predicted=predict(models{fold,m},FT_GT_test(:,1:36));
        end
        window_predictions.(model_names(m))(test)=predicted;
        C=confusionmat(FT_GT_test(:,37),predicted,'Order',class_order);
        WindowConfusionMatrix(:,:,fold,m)=C;
        [metric,per_class]=scoreMatrix(C,"subject",test_subject,model_names(m),class_order);
        window_metrics=[window_metrics;metric]; %#ok<AGROW>
        window_per_class=[window_per_class;per_class]; %#ok<AGROW>

        %% 5. 逐樣本回填：後面的視窗覆蓋重疊處，尾段沿用最後預測
        sampleC=zeros(9,9);
        for i=1:length(trial_names)
            rows=find(window_index.trial_index==i & test);
            if isempty(rows), continue; end
            prediction=NaN(height(trial_data{i}),1);
            for w=1:length(rows)
                interval=window_index.start_row(rows(w)):window_index.end_row(rows(w));
                prediction(interval)=window_predictions.(model_names(m))(rows(w));
            end
            last_row=window_index.end_row(rows(end));
            prediction(last_row+1:end)=window_predictions.(model_names(m))(rows(end));
            assert(all(isfinite(prediction)) && length(prediction)==height(trial_data{i}));
            sample_predictions{i}.(model_names(m))=prediction;
            sampleC=sampleC+confusionmat(trial_data{i}.activity_id,prediction,'Order',class_order);
        end
        SampleConfusionMatrix(:,:,fold,m)=sampleC;
        [metric,per_class]=scoreMatrix(sampleC,"subject",test_subject,model_names(m),class_order);
        sample_metrics=[sample_metrics;metric]; %#ok<AGROW>
        sample_per_class=[sample_per_class;per_class]; %#ok<AGROW>
    end
    fprintf('完成測試受試者 %d：KNN、DT、NB\n',test_subject);
end

%% 6. 整體混淆矩陣與指標：先加總各測試折的矩陣，再計算
WindowOverallConfusionMatrix=zeros(9,9,3);
SampleOverallConfusionMatrix=zeros(9,9,3);
for m=1:3
    C=sum(WindowConfusionMatrix(:,:,:,m),3);
    WindowOverallConfusionMatrix(:,:,m)=C;
    [metric,per_class]=scoreMatrix(C,"overall",NaN,model_names(m),class_order);
    window_metrics=[window_metrics;metric]; %#ok<AGROW>
    window_per_class=[window_per_class;per_class]; %#ok<AGROW>
    C=sum(SampleConfusionMatrix(:,:,:,m),3);
    SampleOverallConfusionMatrix(:,:,m)=C;
    [metric,per_class]=scoreMatrix(C,"overall",NaN,model_names(m),class_order);
    sample_metrics=[sample_metrics;metric]; %#ok<AGROW>
    sample_per_class=[sample_per_class;per_class]; %#ok<AGROW>
end
for i=1:length(trial_names)
    if ~isempty(sample_predictions{i})
        eval(char("prediction_"+trial_names(i)+" = sample_predictions{i};"));
    end
end
% 保留和 PAMAP2.m 相近的分組向量，方便查看訓練／測試分組。
data_traintest_matrix=window_index.subject;

%% 7. 顯示模型比較圖，不存檔（Accuracy 介於 0 與 1）
figure('Name','LOSO activity recognition','NumberTitle','off','WindowStyle','normal');
labels=["subject"+compose('%02d',subject_ids);"overall"];
subplot(2,1,1);
plot(reshape(window_metrics.accuracy,3,[])','-o'); grid on; ylim([0 1]);
xticks(1:length(labels)); xticklabels(labels); ylabel('Accuracy');
title('Window evaluation'); legend(model_names,'Location','best');
subplot(2,1,2);
plot(reshape(sample_metrics.accuracy,3,[])','-o'); grid on; ylim([0 1]);
xticks(1:length(labels)); xticklabels(labels); ylabel('Accuracy');
title('Offline sample evaluation'); legend(model_names,'Location','best');
disp(window_metrics); disp(sample_metrics);
%% 8. GT／Prediction 方波與混淆矩陣，只顯示 Figure
if ShowDiagnosticPlots
    for i=1:length(trial_names)
        if isempty(sample_predictions{i}), continue; end
        data=sample_predictions{i};
        figure('Name',char("GT / Prediction "+trial_names(i)),'NumberTitle','off');
        for m=1:3
            subplot(3,1,m);
            seconds=data.timestamp_unix_s-data.timestamp_unix_s(1);
            stairs(seconds,data.activity_id,'k'); hold on;
            stairs(seconds,data.(model_names(m))); grid on; ylim([-.5 8.5]); yticks(0:8);
            title(model_names(m)); xlabel('Seconds'); ylabel('Activity ID'); legend('GT','Prediction');
        end
    end
    for kind=1:2
        figure('Name',char("Confusion "+string(kind)),'NumberTitle','off');
        for m=1:3
            subplot(1,3,m);
            if kind==1, C=WindowOverallConfusionMatrix(:,:,m); else, C=SampleOverallConfusionMatrix(:,:,m); end
            imagesc(0:8,0:8,C); axis square; colorbar; xticks(0:8); yticks(0:8);
            xlabel('Prediction'); ylabel('GT'); title(model_names(m));
        end
    end
end

%% 9. 可選：匯出給 iPhone。資料與 GT 供手機獨立計算，reference 只供比對
if ExportPhonePackage || strlength(phone_export_path)>0
    if strlength(phone_export_path)==0
        [file,folder]=uiputfile('*.json','匯出手機訓練資料','activity_training.json');
        if ~isequal(file,0), phone_export_path=string(fullfile(folder,file)); end
    end
    if strlength(phone_export_path)>0
        phone_trials={}; phone_sample_reference={};
        for i=1:length(trial_names)
            if isempty(sample_predictions{i}), continue; end
            data=trial_data{i};
            numbers=regexp(trial_names(i),'^subject(\d+)_trial(\d+)$','tokens','once');
            item=struct('subject',str2double(numbers{1}),'trial',str2double(numbers{2}), ...
                'session_id',char(data.session_id(1)),'rows',data{:,2:11});
            phone_trials{end+1}=item; %#ok<SAGROW>
            phone_sample_reference{end+1}=sample_predictions{i}.KNN'; %#ok<SAGROW>
        end
        messages="";
        if exist('sync_summary','var'), messages=sync_summary.message; end
        reference=struct('features',FT_GT(:,1:36),'predictions',window_predictions.KNN', ...
            'sample_predictions',{phone_sample_reference});
        payload=jsonencode(struct('version',1,'ws',WS,'sp',SP,'trials',{phone_trials}, ...
            'reference',reference,'warnings',{cellstr(messages)}));
        bytes=unicode2native(payload,'UTF-8');
        % 使用 macOS shasum，避免依賴 MATLAB Java runtime。
        payload_file=string(tempname);
        fid=fopen(payload_file,'wb'); fwrite(fid,bytes,'uint8'); fclose(fid);
        cleanup=onCleanup(@()delete(payload_file));
        [code,hash_text]=system(sprintf('/usr/bin/shasum -a 256 "%s"',payload_file));
        if code~=0, error('activity:Hash','SHA-256 計算失敗。'); end
        dataset_id=extractBefore(string(strtrim(hash_text)),65);
        clear cleanup;
        envelope=jsonencode(struct('payload',payload,'sha256',dataset_id));
        fid=fopen(phone_export_path,'w','n','UTF-8');
        if fid<0, error('activity:Export','無法寫入手機資料。'); end
        cleanup=onCleanup(@()fclose(fid)); fprintf(fid,'%s',envelope); clear cleanup;
        fprintf('手機資料已匯出：%s\n',phone_export_path);
    end
end

%% 10. 可選：匯入手機結果到 Workspace，核對每個視窗與逐樣本預測
if ImportPhoneResult || strlength(phone_import_path)>0
    if strlength(phone_import_path)==0
        [file,folder]=uigetfile('*.json','選擇手機評估結果');
        if ~isequal(file,0), phone_import_path=string(fullfile(folder,file)); end
    end
    if strlength(phone_import_path)>0
        phone_result=jsondecode(fileread(phone_import_path));
        expected=window_predictions.KNN;
        assert(phone_result.version==1 && numel(phone_result.predictions)==numel(expected), ...
            '手機結果版本或視窗數不符。');
        if ~exist('dataset_id','var'), error('activity:Identity','請同次執行匯出資料以核對 dataset_id。'); end
        assert(strcmp(phone_result.dataset_id,dataset_id),'手機結果不是目前這批資料。');
        % Swift JSONEncoder 的物件欄位順序可不同，MATLAB 可能解成 cell。
        if iscell(phone_result.windows)
            ordered=cellfun(@orderfields,phone_result.windows,'UniformOutput',false);
            phone_result.windows=vertcat(ordered{:});
        end
        assert(numel(phone_result.windows)==height(window_index),'手機視窗索引數量不符。');
        valid_trials=find(~cellfun(@isempty,sample_predictions));
        [~,compact_trial]=ismember(window_index.trial_index,valid_trials);
        assert(isequal([phone_result.windows.subject]',window_index.subject) && ...
            isequal([phone_result.windows.trial_index]',compact_trial) && ...
            isequal([phone_result.windows.start_row]',window_index.start_row) && ...
            isequal([phone_result.windows.end_row]',window_index.end_row) && ...
            isequal([phone_result.windows.gt]',FT_GT(:,37)), '手機視窗或 GT 不符。');
        phone_features=reshape([phone_result.windows.features],36,[])';
        assert(all(abs(phone_features-FT_GT(:,1:36))<=1e-10+1e-8*abs(FT_GT(:,1:36)),'all'), ...
            '手機特徵超出容許差異。');
        phone_window_metrics=emptyMetrics(); phone_sample_metrics=emptyMetrics();
        phone_samples=phone_result.sample_predictions;
        if ~iscell(phone_samples)
            phone_samples=mat2cell(phone_samples,ones(size(phone_samples,1),1),size(phone_samples,2));
        end
        assert(numel(phone_samples)==numel(valid_trials),'手機逐樣本試驗數不符。');
        phoneC=zeros(9); sampleC=zeros(9);
        for fold=1:length(subject_ids)
            test=window_index.subject==subject_ids(fold);
            predicted=phone_result.predictions(test);
            assert(all(ismember(predicted,0:8)),'手機預測 ID 超出範圍。');
            C=confusionmat(FT_GT(test,37),predicted,'Order',class_order);
            [metric,~]=scoreMatrix(C,"subject",subject_ids(fold),"KNN",class_order);
            phone_window_metrics=[phone_window_metrics;metric]; %#ok<SAGROW>
            phoneC=phoneC+C; foldC=zeros(9);
            for j=1:length(valid_trials)
                i=valid_trials(j);
                if ~any(window_index.trial_index(test)==i), continue; end
                predicted=phone_samples{j}(:);
                assert(length(predicted)==height(trial_data{i}) && all(ismember(predicted,0:8)), ...
                    '手機逐樣本長度或標籤不符。');
                foldC=foldC+confusionmat(trial_data{i}.activity_id,predicted,'Order',class_order);
            end
            [metric,~]=scoreMatrix(foldC,"subject",subject_ids(fold),"KNN",class_order);
            phone_sample_metrics=[phone_sample_metrics;metric]; %#ok<SAGROW>
            sampleC=sampleC+foldC;
        end
        [metric,~]=scoreMatrix(phoneC,"overall",NaN,"KNN",class_order);
        phone_window_metrics=[phone_window_metrics;metric];
        [metric,~]=scoreMatrix(sampleC,"overall",NaN,"KNN",class_order);
        phone_sample_metrics=[phone_sample_metrics;metric];
        window_difference=abs(phone_window_metrics.accuracy-window_metrics.accuracy(window_metrics.model=="KNN"));
        sample_difference=abs(phone_sample_metrics.accuracy-sample_metrics.accuracy(sample_metrics.model=="KNN"));
        phone_comparison=table(phone_window_metrics.scope,phone_window_metrics.subject, ...
            phone_window_metrics.accuracy,phone_sample_metrics.accuracy,window_difference,sample_difference, ...
            window_difference<=.01 & sample_difference<=.01, ...
            'VariableNames',{'scope','subject','phone_window_accuracy','phone_sample_accuracy', ...
            'window_difference','sample_difference','parity_passed'});
        disp(phone_comparison);
    end
end

% 輸入 table 不變；清除暫存變數，留下結果與設定供查看。
clearvars -except subject*_trial* keyframe_times sync_summary WS SP class_order model_names ...
    FT_GT FT_GT_subject* feature_names window_index training_summary data_traintest_matrix ...
    window_predictions sample_predictions prediction_subject* subject_ids models training_class_counts ...
    WindowConfusionMatrix SampleConfusionMatrix WindowOverallConfusionMatrix SampleOverallConfusionMatrix ...
    window_metrics sample_metrics window_per_class sample_per_class phone_result phone_comparison phone_window_metrics phone_sample_metrics dataset_id;

%% 小函式：輸入驗證與混淆矩陣計算；訓練主流程都在上面
function validateTrial(data,axes)
required=["session_id","sequence","timestamp_unix_s","watch_uptime_s",axes,"activity_id"];
if ~istable(data) || ~isequal(string(data.Properties.VariableNames),required)
    error('activity:LabelSchema','輸入須為 labeling 的 11 欄 table。');
end
if isempty(data), return; end
values=data{:,2:11};
if ~isnumeric(values) || any(~isfinite(values),'all') || ...
        any(~ismember(data.activity_id,0:8)) || any(diff(data.timestamp_unix_s)<=0) || ...
        any(diff(data.sequence)<=0) || any(diff(data.watch_uptime_s)<=0) || ...
        any(mod(data.sequence,1)~=0) || any(ismissing(data.session_id)) || ...
        numel(unique(data.session_id))~=1
    error('activity:LabelData','標籤、數值、時間順序或 session_id 不正確。');
end
end

function metrics=emptyMetrics()
metrics=table('Size',[0 8],'VariableTypes',{'string','double','string','double','double','double','double','double'}, ...
    'VariableNames',{'scope','subject','model','accuracy','macro_sensitivity','macro_precision','macro_recall','macro_f1'});
end

function metrics=emptyClassMetrics()
metrics=table('Size',[0 8],'VariableTypes',{'string','double','string','double','double','double','double','double'}, ...
    'VariableNames',{'scope','subject','model','activity_id','sensitivity','precision','recall','f1'});
end

function [metrics,per_class]=scoreMatrix(C,scope,subject,model,order)
% 分母為 0 時為 NaN；macro 平均忽略 NaN，不把不存在的類別當成零分。
sensitivity=diag(C)./sum(C,2);
precision=diag(C)./sum(C,1)';
accuracy=sum(diag(C))/sum(C,'all');
f1=2*diag(C)./(sum(C,2)+sum(C,1)');
schema=emptyMetrics(); class_schema=emptyClassMetrics();
metrics=table(scope,subject,model,accuracy,mean(sensitivity,'omitnan'),mean(precision,'omitnan'),mean(sensitivity,'omitnan'),mean(f1,'omitnan'), ...
    'VariableNames',schema.Properties.VariableNames);
per_class=table(repmat(scope,9,1),repmat(subject,9,1),repmat(model,9,1), ...
    order(:),sensitivity,precision,sensitivity,f1,'VariableNames',class_schema.Properties.VariableNames);
end
