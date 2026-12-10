%% 1. 先 Run label_activity_data.m，再 Run 本檔（訓練資料內調參的 LOSO）
% PAMAP2.m：切窗/mode GT；FallAllD.m：八統計；humanActivityRecognitionUsingSmartphones.m：SVM。
% 第 9 章流程：每次試驗獨立切窗、64 特徵、mode GT。
% 外層受試者只做最後測試，不參與 WS／重疊率選擇；結果只留 Workspace／Figure；XGBoost 暫存 JSON 用畢刪除。
clc;
close all;
clear FT_GT FT_GT_subject* prediction_subject* models WindowConfusionMatrix SampleConfusionMatrix ...
    WindowOverallConfusionMatrix SampleOverallConfusionMatrix window_metrics sample_metrics ...
    window_per_class sample_per_class window_predictions sample_predictions training_class_counts ...
    survey_results selected_settings validation_split error_segments fold_features model_timing ...
    phone_result phone_comparison phone_window_metrics phone_sample_metrics dataset_id;

NominalFs = 60;
CoarseWS = [60 90 120 150 180];
OverlapRatios = [0 0.50 0.75];
FineStep = 15;
RandomSeed = 0;
ShowDiagnosticPlots = true;
ExportPhonePackage = false;
ImportPhoneResult = false;
% 手機目前只支援 KNN、WS=100／SP=50；不能冒用舊契約匯出 RF。
if ExportPhonePackage || ImportPhoneResult || ...
        strlength(string(getenv('ACTIVITY_PHONE_EXPORT')))>0 || strlength(string(getenv('ACTIVITY_PHONE_IMPORT')))>0
    error('activity:PhoneCompatibility','目前手機只支援舊版 KNN、100/50。RF 與視窗搜尋結果暫不支援手機交換。');
end
if isempty(ver('stats')), error('activity:Toolbox','需要 Statistics and Machine Learning Toolbox。'); end
validateSurvey(CoarseWS,OverlapRatios,FineStep,NominalFs,RandomSeed);
model_names=["RF","AdaBoost","DT","NB","SVM","XGBoost"];
class_order=0:8;
feature_names=featureNames();
% 可改為自己的相容 Python；設為 "" 時使用目前 pyenv。
PythonExecutable = fullfile(getenv('HOME'),'.venvs','smoking-matlab','bin','python');

xgboost_environment=checkXGBoost(PythonExecutable);

%% 2. 收集已標註資料；搜尋範圍內每份試驗至少要有一個完整視窗
[trial_names,trial_data,training_summary]=collectTrials(max(CoarseWS),0);
subject_ids=unique(training_summary.subject);
if numel(subject_ids)<3
    error('activity:TooFewSubjects','巢狀受試者驗證至少需要三位受試者。');
end
training_summary.windows=zeros(height(training_summary),1);
training_summary.WS=zeros(height(training_summary),1); training_summary.SP=training_summary.WS;
fold_count=numel(subject_ids); model_count=numel(model_names);
models=cell(fold_count,model_count); fold_features=cell(fold_count,1);
WindowConfusionMatrix=zeros(9,9,fold_count,model_count);
SampleConfusionMatrix=zeros(9,9,fold_count,model_count);
sample_predictions=cell(numel(trial_names),1);
FT_GT=[]; window_index=table(); window_predictions=table();
window_metrics=table(); sample_metrics=table(); window_per_class=table(); sample_per_class=table();
survey_results=emptySurvey(); selected_settings=table(); validation_split=table();
feature_warnings=emptyFeatureWarnings();
error_segments=emptySegments(); model_timing=table(); training_class_counts=zeros(fold_count,9);

%% 3. 各輪用其他受試者內部驗證，選完設定才建立外層測試視窗
for fold=1:fold_count
    test_subject=subject_ids(fold);
    split=training_summary(:,{'trial_index','subject','trial','workspace_name'});
    split.outer_fold=repmat(fold,height(split),1);
    split.is_outer_test=split.subject==test_subject;
    split.inner_fold=zeros(height(split),1);
    inner_subjects=unique(split.subject(~split.is_outer_test));
    for g=1:numel(inner_subjects)
        split.inner_fold(split.subject==inner_subjects(g))=g;
    end
    validation_split=[validation_split;split]; %#ok<AGROW>
    fprintf('\n外層測試受試者 %d：只在其餘受試者內部搜尋。\n',test_subject);
    [survey,best]=surveyWindows(trial_data,training_summary,split,CoarseWS,OverlapRatios,FineStep,NominalFs,RandomSeed,fold);
    survey_results=[survey_results;survey]; selected_settings=[selected_settings;best]; %#ok<AGROW>
    WS=best.WS; SP=best.SP;
    if ShowDiagnosticPlots, plotSurvey(survey,best,"LOSO validation: subject "+test_subject); end

    [features,index,foldWarnings]=makeWindows(trial_data,training_summary,(1:height(training_summary))',WS,SP,fold);
    feature_warnings=[feature_warnings;foldWarnings]; %#ok<AGROW>
    test=index.subject==test_subject; train=~test;
    fold_features{fold}=struct('FT_GT',features,'window_index',index,'is_train',train,'is_test',test,'WS',WS,'SP',SP,'feature_warnings',foldWarnings);
    for c=1:9, training_class_counts(fold,c)=sum(features(train,end)==class_order(c)); end
    fitTimes=zeros(1,model_count);
    for m=1:model_count
        timer=tic;
        models{fold,m}=fitActivityModel(features(train,1:end-1),features(train,end),model_names(m),RandomSeed+fold*1000+100+m);
        fitTimes(m)=toc(timer);
    end

    %% 4. 六模型共用選定設定，測試預測直接用於混淆矩陣與疊圖
    test_ids=find(split.is_outer_test);
    [win,samples,WC,SC,wm,sm,wp,sp,segments,timing]=evaluateModels(models(fold,:),model_names,features(test,:), ...
        index(test,:),trial_data,training_summary,test_ids,"subject",fold,fitTimes);
    FT_GT=[FT_GT;features(test,:)]; window_index=[window_index;index(test,:)]; %#ok<AGROW>
    window_predictions=[window_predictions;win]; %#ok<AGROW>
    WindowConfusionMatrix(:,:,fold,:)=reshape(WC,9,9,1,model_count);
    SampleConfusionMatrix(:,:,fold,:)=reshape(SC,9,9,1,model_count);
    window_metrics=[window_metrics;wm]; sample_metrics=[sample_metrics;sm]; %#ok<AGROW>
    window_per_class=[window_per_class;wp]; sample_per_class=[sample_per_class;sp]; %#ok<AGROW>
    error_segments=[error_segments;segments]; model_timing=[model_timing;timing]; %#ok<AGROW>
    for i=test_ids'
        sample_predictions{i}=samples{i};
        training_summary.windows(i)=sum(test & index.trial_index==i);
        training_summary.WS(i)=WS; training_summary.SP(i)=SP;
        trial_features=features(test & index.trial_index==i,:);
        eval(char("FT_GT_"+trial_names(i)+" = trial_features;"));
        eval(char("prediction_"+trial_names(i)+" = samples{i};"));
    end
    if ShowDiagnosticPlots
        plotDiagnostics(win,samples,trial_data,training_summary,test_ids,model_names,segments,WS,SP,fold);
    end
end

%% 5. 合併外層測試混淆矩陣，再計算整體指標（各輪 WS 可能不同）
WindowOverallConfusionMatrix=zeros(9,9,model_count); SampleOverallConfusionMatrix=WindowOverallConfusionMatrix;
for m=1:model_count
    C=sum(WindowConfusionMatrix(:,:,:,m),3); WindowOverallConfusionMatrix(:,:,m)=C;
    [metric,per]=scoreMatrix(C,"overall",NaN,model_names(m));
    window_metrics=[window_metrics;metric]; window_per_class=[window_per_class;per]; %#ok<AGROW>
    C=sum(SampleConfusionMatrix(:,:,:,m),3); SampleOverallConfusionMatrix(:,:,m)=C;
    [metric,per]=scoreMatrix(C,"overall",NaN,model_names(m));
    sample_metrics=[sample_metrics;metric]; sample_per_class=[sample_per_class;per]; %#ok<AGROW>
end
data_traintest_matrix=window_index.subject;
if ShowDiagnosticPlots
    plotEvaluation(WindowOverallConfusionMatrix,SampleOverallConfusionMatrix, ...
        window_metrics(window_metrics.scope=="overall",:),sample_metrics(sample_metrics.scope=="overall",:),model_names,"LOSO final test");
end
fprintf('\n內部驗證設定\n');
disp(selected_settings(:,{'outer_fold','WS','SP','overlap_actual','accuracy','macro_f1','boundary'}));
fprintf('\n視窗測試\n'); disp(window_metrics);
fprintf('\n逐樣本測試（離線）\n'); disp(sample_metrics);
fprintf('\n耗時（秒）與 XGBoost 一致性\n'); disp(model_timing);
fprintf('搜尋 Accuracy 是內部驗證；上表為未參與調參的外層測試。90%% 是目標，不代表已達成。\n');
% 只保留輸入、設定及結果；holdout_* 是另一支程式的獨立結果。
clearvars -except subject*_trial* keyframe_times sync_summary holdout_* NominalFs CoarseWS OverlapRatios FineStep RandomSeed ...
    ShowDiagnosticPlots ExportPhonePackage ImportPhoneResult WS SP class_order model_names feature_names ...
    trial_names training_summary subject_ids models fold_features FT_GT FT_GT_subject* window_index ...
    window_predictions sample_predictions prediction_subject* data_traintest_matrix training_class_counts ...
    WindowConfusionMatrix SampleConfusionMatrix WindowOverallConfusionMatrix SampleOverallConfusionMatrix ...
    window_metrics sample_metrics window_per_class sample_per_class survey_results selected_settings ...
    validation_split error_segments model_timing feature_warnings PythonExecutable xgboost_environment;

%% 小函式：讀取驗證、切窗、內部驗證搜尋、分類與圖形
function [names,data,info]=collectTrials(minimumRows,exactCount)
names=string(evalin('caller','who'));
names=sort(names(~cellfun(@isempty,regexp(cellstr(names),'^subject\d+_trial\d+$','once'))));
if isempty(names) || (exactCount>0 && numel(names)~=exactCount)
    error('activity:TrialCount','需要 %d 份試驗，目前找到 %d 份。請先執行 labeling。',exactCount,numel(names));
end
data=cell(numel(names),1);
info=table('Size',[0 8],'VariableTypes',{'double','double','double','string','double','double','string','string'}, ...
    'VariableNames',{'trial_index','subject','trial','workspace_name','samples','effective_hz','status','message'});
axes=["ax_m_s2","ay_m_s2","az_m_s2","gx_deg_s","gy_deg_s","gz_deg_s"];
required=["session_id","sequence","timestamp_unix_s","watch_uptime_s",axes,"activity_id"];
for i=1:numel(names)
    d=evalin('caller',char(names(i)));
    if ~istable(d) || ~isequal(string(d.Properties.VariableNames),required)
        error('activity:InvalidTrial','%s 必須是 labeling 的 11 欄 table。',names(i));
    end
    if height(d)<minimumRows
        error('activity:InvalidTrial','%s 只有 %d 筆，搜尋範圍要求至少 %d 筆；不跳過試驗。',names(i),height(d),minimumRows);
    end
    values=d{:,2:11};
    if ~isnumeric(values) || any(~isfinite(values),'all') || ...
            any(~ismember(d.activity_id,0:8)) || any(diff(d.sequence)<=0) || ...
            any(mod(d.sequence,1)~=0) || any(diff(d.timestamp_unix_s)<=0) || ...
            any(diff(d.watch_uptime_s)<=0) || any(ismissing(d.session_id)) || numel(unique(d.session_id))~=1
        error('activity:InvalidTrial','%s 的數值、時間、sequence 或活動標籤無效。',names(i));
    end
    numbers=regexp(names(i),'^subject(\d+)_trial(\d+)$','tokens','once');
    subject=str2double(numbers{1}); trial=str2double(numbers{2});
    if any(info.subject==subject & info.trial==trial)
        error('activity:DuplicateTrial','%s 的 subject/trial 已存在。',names(i));
    end
    data{i}=d;
    info=[info;{i,subject,trial,names(i),height(d),(height(d)-1)/(d.timestamp_unix_s(end)-d.timestamp_unix_s(1)), ...
        "success","保留原值；各試驗獨立切窗，未重新取樣。"}]; %#ok<AGROW>
end
end

function validateSurvey(coarse,overlap,fine,fs,seed)
validateattributes(coarse,{'double'},{'vector','integer','>=',2,'finite','nonempty'});
validateattributes(overlap,{'double'},{'vector','>=',0,'<',1,'finite','nonempty'});
validateattributes(fine,{'double'},{'scalar','integer','positive'});
validateattributes(fs,{'double'},{'scalar','positive','finite'});
validateattributes(seed,{'double'},{'scalar','integer','nonnegative','<=',2^32-100000});
end

function [FT,index,featureWarnings]=makeWindows(data,info,ids,WS,SP,fold)
FT=[]; featureWarnings=emptyFeatureWarnings();
index=table('Size',[0 13], ...
    'VariableTypes',{'double','double','double','string','double','double','double','double','double','double','double','double','double'}, ...
    'VariableNames',{'subject','trial','trial_index','workspace_name','start_row','end_row','outer_fold','WS','SP', ...
    'start_unix_s','end_unix_s','gt_purity','gt_transitions'});
for i=ids(:)'
    d=data{i};
    count=floor((height(d)-WS)/SP)+1;
    if count<1, error('activity:ShortTrial','%s 不足一個視窗。',info.workspace_name(i)); end
    % 第 8 章合成值：先逐樣本計算，再像 FallAllD.m 一樣逐訊號取統計。
    sixAxes=d{:,5:10};
    Racc=sqrt(sum(sixAxes(:,1:3).^2,2));
    Rav=sqrt(sum(sixAxes(:,4:6).^2,2));
    signals=[sixAxes,Racc,Rav];
    ft=zeros(count,65); purity=zeros(count,1); changes=purity;
    signalNames=["ax","ay","az","gx","gy","gz","Racc","Rav"];
    starts=(1+(0:count-1)*SP)'; ends=starts+WS-1;
    for w=1:count
        interval=starts(w):ends(w);
        for k=1:8
            x=signals(interval,k);
            if all(x==x(1))
                % 常數訊號沒有定義偏度/峰度；明確代入 0 並保留追蹤資料。
                ku=0; sk=0;
                featureWarnings=[featureWarnings;{fold,info.workspace_name(i),WS,SP,w, ...
                    starts(w),ends(w),signalNames(k),"常數視窗：kurtosis/skewness 以 0 代替。"}]; %#ok<AGROW>
            else
                ku=kurtosis(x,1); sk=skewness(x,1);
            end
            column=1+(k-1)*8;
            ft(w,column:column+7)=[mean(x),std(x),var(x),max(x),min(x),range(x),ku,sk];
        end
        gt=d.activity_id(interval);
        ft(w,end)=mode(gt);
        purity(w)=sum(gt==ft(w,end))/WS;
        changes(w)=sum(diff(gt)~=0);
    end
    if any(~isfinite(ft),'all'), error('activity:NonfiniteFeature','%s 有非有限特徵。',info.workspace_name(i)); end
    FT=[FT;ft]; %#ok<AGROW>
    index=[index;table(repmat(info.subject(i),count,1),repmat(info.trial(i),count,1),repmat(i,count,1), ...
        repmat(info.workspace_name(i),count,1),starts,ends,repmat(fold,count,1),repmat(WS,count,1),repmat(SP,count,1), ...
        d.timestamp_unix_s(starts),d.timestamp_unix_s(ends),purity,changes,'VariableNames',index.Properties.VariableNames)]; %#ok<AGROW>
end
end

function warnings=emptyFeatureWarnings()
warnings=table('Size',[0 9], ...
    'VariableTypes',{'double','string','double','double','double','double','double','string','string'}, ...
    'VariableNames',{'outer_fold','workspace_name','WS','SP','window','start_row','end_row','signal','message'});
end

function names=featureNames()
names=strings(1,64);
signals=["ax_m_s2","ay_m_s2","az_m_s2","gx_deg_s","gy_deg_s","gz_deg_s","Racc","Rav"];
features=["mean","std","var","max","min","range","kurtosis","skewness"];
for k=1:8
    for j=1:8, names((k-1)*8+j)=signals(k)+"_"+features(j); end
end
end

function environment=checkXGBoost(pythonExecutable)
% MathWorks: importModelFromXGBoost (R2026a+)，官方測試至 XGBoost 3.1。
% https://www.mathworks.com/help/stats/importmodelfromxgboost.html
if isempty(which('importModelFromXGBoost'))
    error('activity:XGBoostEnvironment','需要 MATLAB R2026a+ 的 importModelFromXGBoost。');
end
try
    current=pyenv;
    if strlength(pythonExecutable)>0
        if ~isfile(pythonExecutable), error('找不到 PythonExecutable：%s',pythonExecutable); end
        if current.Status=="NotLoaded"
            pyenv('Version',pythonExecutable,'ExecutionMode','OutOfProcess');
        elseif string(current.Executable)~=string(pythonExecutable)
            error('Python 已載入其他環境；請重新啟動 MATLAB，或讓 PythonExecutable 指向已載入環境。');
        end
    end
    xgb=py.importlib.import_module('xgboost'); np=py.importlib.import_module('numpy');
    sklearn=py.importlib.import_module('sklearn');
    version=string(py.getattr(xgb,'__version__'));
    if ~startsWith(version,"3.1."), error('本專案使用 XGBoost 3.1.x，目前為 %s。',version); end
    py.sklearn.base.is_classifier(xgb.XGBClassifier());
    current=pyenv;
    environment=struct('python',current.Version,'executable',current.Executable, ...
        'numpy',string(py.getattr(np,'__version__')),'scikit_learn',string(py.getattr(sklearn,'__version__')), ...
        'xgboost',version,'device',"cpu",'n_jobs',1);
catch exception
    error('activity:XGBoostEnvironment', ...
        'XGBoost 環境未就緒：%s\n請設定 PythonExecutable；以該 Python 執行 -m pip install -r matlab/requirements-xgboost.txt。',exception.message);
end
end

function model=fitActivityModel(X,Y,name,seed)
if size(X,1)<3 || numel(unique(Y))<2
    error('activity:TrainingClasses','訓練資料至少需要三個視窗與兩種類別。');
end
rng(seed,'twister');
switch name
    case "RF"
        tree=templateTree('NumVariablesToSample',6,'MinLeafSize',1,'MaxNumSplits',size(X,1)-1);
        model=fitcensemble(X,Y,'Method','Bag','NumLearningCycles',100,'Learners',tree);
    case "AdaBoost"
        if numel(unique(Y))<3
            error('activity:AdaBoostClasses','AdaBoostM2 本實驗要求至少三種類別。');
        end
        tree=templateTree('MaxNumSplits',20);
        model=fitcensemble(X,Y,'Method','AdaBoostM2','NumLearningCycles',100,'LearnRate',0.1,'Learners',tree);
    case "SVM"
        % humanActivityRecognitionUsingSmartphones.m：二次多項式、多類別 ECOC。
        t=templateSVM('KernelFunction','polynomial','PolynomialOrder',2,'Standardize',true);
        model=fitcecoc(X,Y,'Learners',t);
    case "XGBoost"
        % 只傳訓練資料；使用套件預設，不用測試資料 early stopping。
        classes=unique(Y); [~,encoded]=ismember(Y,classes);
        learner=py.xgboost.XGBClassifier(pyargs('random_state',int32(seed),'device','cpu','n_jobs',int32(1)));
        timer=tic;
        learner.fit(py.numpy.array(X),py.numpy.ravel(py.numpy.array(int32(encoded-1))));
        pythonSeconds=toc(timer);
        temporary=string(tempname)+".json";
        cleanup=onCleanup(@()deleteTemporaryModel(temporary));
        timer=tic; learner.save_model(char(temporary));
        imported=importModelFromXGBoost(temporary); importSeconds=toc(timer);
        model=struct('Learner',imported,'ClassNames',classes,'PythonModel',learner, ...
            'python_fit_seconds',pythonSeconds,'import_seconds',importSeconds);
    case "DT"
        model=fitctree(X,Y);
    case "NB"
        model=fitcnb(X,Y);
    otherwise
        error('activity:Model','未知模型 %s。',name);
end
end

function deleteTemporaryModel(path)
if isfile(path), delete(path); end
end

function [prediction,parity]=predictActivityModel(model,X)
parity=struct('python_predict_seconds',NaN,'python_mismatches',NaN);
if isstruct(model) && isfield(model,'PythonModel')
    encoded=double(predict(model.Learner,X));
    prediction=model.ClassNames(encoded(:)+1);
    timer=tic;
    pythonEncoded=double(model.PythonModel.predict(py.numpy.array(X)));
    parity.python_predict_seconds=toc(timer);
    parity.python_mismatches=sum(encoded(:)~=pythonEncoded(:));
    if parity.python_mismatches>0
        error('activity:XGBoostParity','Python 與 MATLAB XGBoost 有 %d 筆預測不同。',parity.python_mismatches);
    end
else
    prediction=predict(model,X);
end
end

function [metrics,per]=scoreMatrix(C,scope,subject,model)
recall=diag(C)./sum(C,2); precision=diag(C)./sum(C,1)';
f1=2*diag(C)./(sum(C,2)+sum(C,1)');
metrics=table(string(scope),subject,string(model),trace(C)/sum(C,'all'),mean(recall,'omitnan'), ...
    mean(precision,'omitnan'),mean(recall,'omitnan'),mean(f1,'omitnan'), ...
    'VariableNames',{'scope','subject','model','accuracy','macro_sensitivity','macro_precision','macro_recall','macro_f1'});
per=table(repmat(string(scope),9,1),repmat(subject,9,1),repmat(string(model),9,1),(0:8)',recall,precision,recall,f1, ...
    'VariableNames',{'scope','subject','model','activity_id','sensitivity','precision','recall','f1'});
end

function results=emptySurvey()
results=table('Size',[0 16], ...
    'VariableTypes',{'double','string','double','double','double','double','double','double','double','double','double','double','string','string','cell','cell'}, ...
    'VariableNames',{'outer_fold','stage','WS','SP','overlap_requested','overlap_actual','window_seconds','step_seconds', ...
    'accuracy','macro_f1','fit_seconds','predict_seconds','status','message','confusion','inner_details'});
end

function best=chooseSetting(results)
valid=results.status=="success" & isfinite(results.accuracy);
if ~any(valid), error('activity:SurveyFailed','所有內部驗證皆失敗：%s',strjoin(unique(results.message)," | ")); end
ranked=sortrows(results(valid,:),{'accuracy','macro_f1','WS','overlap_requested'},{'descend','descend','ascend','ascend'});
best=ranked(1,:);
end

function [results,best]=surveyWindows(data,info,split,coarse,overlaps,fine,fs,seed,fold)
% split.inner_fold=0 是外層測試：這些試驗不送入候選特徵與 RF 訓練。
results=emptySurvey();
stage_names=["coarse","fine"];
training_ids=split.trial_index(~split.is_outer_test);
groups=unique(split.inner_fold(~split.is_outer_test));
if numel(groups)<2, error('activity:InnerFolds','內部驗證至少需要兩組。'); end
for stage=1:2
    if stage==1
        candidates=unique(coarse(:)');
    else
        coarse_best=chooseSetting(results);
        candidates=unique([coarse_best.WS-fine,coarse_best.WS+fine]);
        candidates=candidates(candidates>=min(coarse) & candidates<=max(coarse));
    end
    for WS=candidates
        for overlap=unique(overlaps(:)')
            SP=max(1,round(WS*(1-overlap)));
            if any(results.WS==WS & results.SP==SP), continue; end
            C=zeros(9); fit_seconds=0; predict_seconds=0; status="success"; message=""; details=struct([]);
            try
                [FT,index,candidateWarnings]=makeWindows(data,info,training_ids,WS,SP,fold);
                for g=groups(:)'
                    validation_ids=split.trial_index(split.inner_fold==g);
                    train_ids=setdiff(training_ids,validation_ids,'stable');
                    test=ismember(index.trial_index,validation_ids); train=~test;
                    timer=tic;
                    model=fitActivityModel(FT(train,1:end-1),FT(train,end),"RF",seed+fold*1000+g);
                    fit_time=toc(timer); timer=tic;
                    pred=predict(model,FT(test,1:end-1)); predict_time=toc(timer);
                    current=confusionmat(FT(test,end),pred,'Order',0:8);
                    C=C+current; fit_seconds=fit_seconds+fit_time; predict_seconds=predict_seconds+predict_time;
                    item=struct('inner_fold',g,'train_trials',train_ids','validation_trials',validation_ids', ...
                        'train_windows',sum(train),'validation_windows',sum(test),'confusion',current, ...
                        'fit_seconds',fit_time,'predict_seconds',predict_time,'seed',seed+fold*1000+g,'feature_warnings',candidateWarnings);
                    details=[details;item]; %#ok<AGROW>
                end
                metric=scoreMatrix(C,"validation",NaN,"RF");
            catch exception
                status="error"; message=string(exception.identifier)+": "+string(exception.message);
                metric=table(NaN,NaN,'VariableNames',{'accuracy','macro_f1'});
            end
            row=table(fold,stage_names(stage),WS,SP,overlap,1-SP/WS,WS/fs,SP/fs, ...
                metric.accuracy,metric.macro_f1,fit_seconds,predict_seconds,status,message,{C},{details}, ...
                'VariableNames',results.Properties.VariableNames);
            results=[results;row]; %#ok<AGROW>
            fprintf('Fold %d %s: WS=%d SP=%d, RF validation Accuracy=%.4f (%s)\n',fold,row.stage,WS,SP,row.accuracy,status);
        end
    end
end
best=chooseSetting(results);
best.validation_accuracy=best.accuracy; best.validation_macro_f1=best.macro_f1;
best.boundary=best.WS==min(coarse) || best.WS==max(coarse);
best.selection_reason="只用內部驗證；依 Accuracy、macro F1、較小 WS、較低重疊率排序。";
if best.boundary
    warning('activity:SurveyBoundary','Fold %d 最佳 WS=%d 位於搜尋邊界，範圍可能不足。',fold,best.WS);
end
end

function segments=emptySegments()
segments=table('Size',[0 13], ...
    'VariableTypes',{'double','double','double','string','string','string','double','double','double','double','double','double','double'}, ...
    'VariableNames',{'outer_fold','subject','trial','workspace_name','model','evaluation','start_index','end_index', ...
    'start_row','end_row','start_unix_s','end_unix_s','error_count'});
end

function segments=errorSegments(gt,pred,t,starts,ends,info,model,evaluation,fold)
segments=emptySegments();
wrong=gt(:)~=pred(:);
first=find(diff([false;wrong])==1); last=find(diff([wrong;false])==-1);
for i=1:numel(first)
    a=first(i); b=last(i);
    segments=[segments;{fold,info.subject,info.trial,info.workspace_name,string(model),string(evaluation), ...
        a,b,starts(a),ends(b),t(a),t(b),b-a+1}]; %#ok<AGROW>
end
end

function [win,samples,WC,SC,wm,sm,wp,sp,segments,timing]=evaluateModels(models,names,FT,index,data,info,ids,scope,fold,fitTimes)
win=index; win.activity_id=FT(:,end); samples=cell(height(info),1);
WC=zeros(9,9,numel(names)); SC=WC; wm=table(); sm=table(); wp=table(); sp=table(); segments=emptySegments(); timing=table();
for i=ids(:)'
    samples{i}=data{i}(:,{'sequence','timestamp_unix_s','activity_id'});
end
subject=info.subject(ids(1));
for m=1:numel(names)
    timer=tic;
    if names(m)=="XGBoost"
        % MATLAB 推論獨立計時，不把 Python parity 比對算進 MATLAB 延遲。
        encoded=double(predict(models{m}.Learner,FT(:,1:end-1)));
        pred=models{m}.ClassNames(encoded(:)+1); predictSeconds=toc(timer);
        [checked,parity]=predictActivityModel(models{m},FT(:,1:end-1));
        assert(isequal(pred,checked));
        pythonFit=models{m}.python_fit_seconds; importTime=models{m}.import_seconds;
    else
        pred=predict(models{m},FT(:,1:end-1)); predictSeconds=toc(timer);
        parity=struct('python_predict_seconds',NaN,'python_mismatches',NaN);
        pythonFit=NaN; importTime=NaN;
    end
    win.(names(m))=pred;
    C=confusionmat(win.activity_id,pred,'Order',0:8); WC(:,:,m)=C;
    [metric,per]=scoreMatrix(C,scope,subject,names(m)); wm=[wm;metric]; wp=[wp;per]; %#ok<AGROW>
    sampleC=zeros(9); timer=tic;
    for i=ids(:)'
        rows=find(index.trial_index==i);
        current=NaN(height(data{i}),1);
        for w=1:numel(rows)
            current(index.start_row(rows(w)):index.end_row(rows(w)))=pred(rows(w));
        end
        current(index.end_row(rows(end))+1:end)=pred(rows(end));
        assert(all(isfinite(current)) && numel(current)==height(data{i}));
        samples{i}.(names(m))=current;
        sampleC=sampleC+confusionmat(data{i}.activity_id,current,'Order',0:8);
        windowErrors=errorSegments(win.activity_id(rows),pred(rows),index.start_unix_s(rows), ...
            index.start_row(rows),index.end_row(rows),info(i,:),names(m),"window",fold);
        sampleRows=(1:height(data{i}))';
        sampleErrors=errorSegments(data{i}.activity_id,current,data{i}.timestamp_unix_s,sampleRows,sampleRows, ...
            info(i,:),names(m),"sample",fold);
        segments=[segments;windowErrors;sampleErrors]; %#ok<AGROW>
    end
    sampleSeconds=toc(timer); SC(:,:,m)=sampleC;
    [metric,per]=scoreMatrix(sampleC,scope,subject,names(m)); sm=[sm;metric]; sp=[sp;per]; %#ok<AGROW>
    timing=[timing;table(fold,names(m),fitTimes(m),predictSeconds,sampleSeconds,pythonFit,importTime, ...
        parity.python_predict_seconds,parity.python_mismatches, ...
        'VariableNames',{'outer_fold','model','fit_seconds','predict_seconds','sample_evaluation_seconds', ...
        'python_fit_seconds','import_seconds','python_predict_seconds','python_mismatches'})]; %#ok<AGROW>
end
end

function plotSurvey(results,best,titleText)
figure('Name',char(titleText),'NumberTitle','off','WindowStyle','normal','Position',[80 80 950 550]); hold on;
ratios=unique(results.overlap_requested); colors=lines(numel(ratios));
for i=1:numel(ratios)
    r=sortrows(results(results.overlap_requested==ratios(i),:),'WS');
    plot(r.WS,r.accuracy,'-','Color',colors(i,:),'DisplayName',sprintf('Requested overlap %.0f%%',100*ratios(i)));
    coarse=r.stage=="coarse"; fine=~coarse;
    scatter(r.WS(coarse),r.accuracy(coarse),35,colors(i,:),'o','HandleVisibility','off');
    scatter(r.WS(fine),r.accuracy(fine),45,colors(i,:),'^','filled','HandleVisibility','off');
end
plot(best.WS,best.accuracy,'kp','MarkerSize',14,'MarkerFaceColor','y','DisplayName','Selected (validation only)');
xlabel('Window size (samples)'); ylabel('RF inner-validation Accuracy'); ylim([0 1]); grid on;
title({char(titleText),'Circle: coarse; triangle: fine; SP is rounded to integer samples'}); legend('Location','best');
end

function plotDiagnostics(win,samples,data,info,ids,names,segments,WS,SP,fold)
for i=ids(:)'
    rows=find(win.trial_index==i);
    for firstModel=1:3:numel(names)
        pageModels=firstModel:min(firstModel+2,numel(names));
        figure('Name',char("GT / Prediction: "+info.workspace_name(i)+" / "+strjoin(names(pageModels),", ")), 'NumberTitle','off','WindowStyle','normal','Position',[60 40 1400 1050]);
        for m=pageModels
            for kind=1:2
                subplot(numel(pageModels),2,(m-firstModel)*2+kind);
                if kind==1
                    t=win.start_unix_s(rows); gt=win.activity_id(rows); pred=win.(names(m))(rows); scope="window";
                else
                    t=data{i}.timestamp_unix_s; gt=data{i}.activity_id; pred=samples{i}.(names(m)); scope="sample";
                end
                seconds=t-data{i}.timestamp_unix_s(1);
                current=segments(segments.workspace_name==info.workspace_name(i) & segments.model==names(m) & segments.evaluation==scope,:);
                hold on;
                % 用一個 patch 畫所有連續錯誤區段，避免大量獨立圖形物件。
                if ~isempty(current)
                    a=current.start_unix_s-data{i}.timestamp_unix_s(1);
                    b=current.end_unix_s-data{i}.timestamp_unix_s(1);
                    if numel(seconds)>1, width=median(diff(seconds)); else, width=.001; end
                    b=b+width; n=numel(a);
                    vertices=[a,-.5*ones(n,1);b,-.5*ones(n,1);b,8.5*ones(n,1);a,8.5*ones(n,1)];
                    patch('Vertices',vertices,'Faces',[(1:n)',(1:n)'+n,(1:n)'+2*n,(1:n)'+3*n], ...
                        'FaceColor',[1 .65 .65],'FaceAlpha',.25,'EdgeColor','none','HandleVisibility','off');
                end
                a=stairs(seconds,gt,'k','LineWidth',1.1,'Tag','CM_GT');
                b=stairs(seconds,pred,'b--','Tag','CM_Prediction');
                wrong=gt~=pred; c=plot(NaN,NaN,'r.','MarkerSize',5);
                if any(wrong), set(c,'XData',seconds(wrong),'YData',pred(wrong)); end
                set([a,b],'UserData',struct('trial_index',i,'model',names(m),'evaluation',scope,'outer_fold',fold));
                grid on; ylim([-.5 8.5]); yticks(0:8); xlim([0,max(.001,seconds(end))]);
                xlabel('Seconds since first retained sample'); ylabel('Activity ID');
                if kind==1, description="Window CM input"; else, description="Offline sample CM input"; end
                title(sprintf('%s %s | %s | WS=%d SP=%d | Acc=%.2f%%', ...
                    info.workspace_name(i),names(m),description,WS,SP,100*mean(gt==pred)),'Interpreter','none');
                legend([a,b,c],{'GT','Prediction','Error'},'Location','best');
            end
        end
    end
end
end

function plotEvaluation(WC,SC,wm,sm,names,titleText)
for kind=1:2
    if kind==1, scope="Window"; else, scope="Offline sample"; end
    figure('Name',char(titleText+" "+scope+" confusion"),'NumberTitle','off','WindowStyle','normal','Position',[60 80 1250 780]);
    for m=1:numel(names)
        subplot(2,3,m);
        if kind==1, C=WC(:,:,m); else, C=SC(:,:,m); end
        imagesc(0:8,0:8,C); axis square; colorbar; xticks(0:8); yticks(0:8);
        xlabel('Prediction'); ylabel('GT'); title(scope+" / "+names(m));
    end
end
figure('Name',char(titleText+" accuracy"),'NumberTitle','off','WindowStyle','normal','Position',[80 80 850 480]);
bar([wm.accuracy sm.accuracy]); xticks(1:numel(names)); xticklabels(names); ylim([0 1]); grid on;
ylabel('Accuracy'); legend('Window','Offline sample','Location','best'); title(titleText,'Interpreter','none');
end
