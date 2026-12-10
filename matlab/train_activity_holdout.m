%% 1. 先 Run labeling，再 Run 本檔：14 次試驗內調參，保留 1 次最後測試
% 同一人的其他試驗可在訓練集，這不是未見受試者的 LOSO。
% PAMAP2.m：切窗/mode GT；FallAllD.m：八統計；humanActivityRecognitionUsingSmartphones.m：SVM。
% 講義風格：各試驗獨立切窗，八訊號 64 特徵與 mode GT；結果只留 Workspace／Figure；XGBoost 暫存 JSON 用畢刪除。
clc;
close all;
clear holdout_*;
holdout_NominalFs = 60;
holdout_CoarseWS = [60 90 120 150 180];
holdout_OverlapRatios = [0 0.50 0.75];
holdout_FineStep = 15;
holdout_RandomSeed = 0;
holdout_ShowDiagnosticPlots = true;
holdout_model_names=["RF","AdaBoost","DT","NB","SVM","XGBoost"];
holdout_class_order=0:8;
holdout_feature_names=featureNames();
% 可改為自己的相容 Python；設為 "" 時使用目前 pyenv。
holdout_PythonExecutable = fullfile(getenv('HOME'),'.venvs','smoking-matlab','bin','python');
if strlength(string(getenv('ACTIVITY_PHONE_EXPORT')))>0 || strlength(string(getenv('ACTIVITY_PHONE_IMPORT')))>0
    error('activity:PhoneCompatibility','手機舊版 KNN/36 特徵與目前六模型/64 特徵不相容。');
end
if isempty(ver('stats')), error('activity:Toolbox','需要 Statistics and Machine Learning Toolbox。'); end
validateSurvey(holdout_CoarseWS,holdout_OverlapRatios,holdout_FineStep,holdout_NominalFs,holdout_RandomSeed);

holdout_xgboost_environment=checkXGBoost(holdout_PythonExecutable);

%% 2. 保留與舊版相同的隨機測試試驗；先抽選，再單獨分配內部驗證組
[holdout_names,holdout_data,holdout_split]=collectTrials(max(holdout_CoarseWS),15);
rng(holdout_RandomSeed,'twister');
holdout_test_index=randi(15);
holdout_test_name=holdout_names(holdout_test_index);
holdout_split.is_test=false(15,1); holdout_split.is_test(holdout_test_index)=true;
holdout_validation_split=holdout_split(:,{'trial_index','subject','trial','workspace_name'});
holdout_validation_split.outer_fold=ones(15,1);
holdout_validation_split.is_outer_test=holdout_split.is_test;
holdout_validation_split.inner_fold=zeros(15,1);
h_train_ids=find(~holdout_split.is_test);
rng(holdout_RandomSeed+101,'twister');
h_order=h_train_ids(randperm(numel(h_train_ids)));
for h_g=1:numel(h_order)
    holdout_validation_split.inner_fold(h_order(h_g))=mod(h_g-1,3)+1;
end
fprintf('最後測試：%s（不參與搜尋）；其餘 14 次試驗內做三折驗證。\n',holdout_test_name);

%% 3. RF 粗／細搜尋，選一組共同設定供六模型比較
[holdout_survey_results,holdout_selected_settings]=surveyWindows(holdout_data,holdout_split,holdout_validation_split, ...
    holdout_CoarseWS,holdout_OverlapRatios,holdout_FineStep,holdout_NominalFs,holdout_RandomSeed,1);
holdout_WS=holdout_selected_settings.WS; holdout_SP=holdout_selected_settings.SP;
if holdout_ShowDiagnosticPlots
    plotSurvey(holdout_survey_results,holdout_selected_settings,"Holdout inner validation");
end
[holdout_FT_GT,holdout_window_index,holdout_feature_warnings]=makeWindows(holdout_data,holdout_split,(1:15)',holdout_WS,holdout_SP,1);
holdout_test_mask=holdout_window_index.trial_index==holdout_test_index;
holdout_train_mask=~holdout_test_mask;
holdout_train_FT_GT=holdout_FT_GT(holdout_train_mask,:);
holdout_test_FT_GT=holdout_FT_GT(holdout_test_mask,:);
holdout_split.windows=zeros(15,1);
for h_i=1:15, holdout_split.windows(h_i)=sum(holdout_window_index.trial_index==h_i); end

%% 4. 用完整 14 次試驗訓練，最後測試只評估一次，不依測試結果重選設定
holdout_models=cell(1,numel(holdout_model_names)); h_fit_times=zeros(1,numel(holdout_model_names));
for h_m=1:numel(holdout_model_names)
    h_timer=tic;
    holdout_models{h_m}=fitActivityModel(holdout_train_FT_GT(:,1:end-1),holdout_train_FT_GT(:,end), ...
        holdout_model_names(h_m),holdout_RandomSeed+1100+h_m);
    h_fit_times(h_m)=toc(h_timer);
end
[holdout_window_predictions,h_samples,holdout_window_confusion,holdout_sample_confusion, ...
    holdout_window_metrics,holdout_sample_metrics,holdout_window_per_class,holdout_sample_per_class, ...
    holdout_error_segments,holdout_model_timing]=evaluateModels(holdout_models,holdout_model_names, ...
    holdout_test_FT_GT,holdout_window_index(holdout_test_mask,:),holdout_data,holdout_split,holdout_test_index,"trial",1,h_fit_times);
holdout_prediction=h_samples{holdout_test_index};

%% 5. 畫出混淆矩陣實際使用的兩條序列，不平滑或修正預測
if holdout_ShowDiagnosticPlots
    plotDiagnostics(holdout_window_predictions,h_samples,holdout_data,holdout_split,holdout_test_index, ...
        holdout_model_names,holdout_error_segments,holdout_WS,holdout_SP,1);
    plotEvaluation(holdout_window_confusion,holdout_sample_confusion,holdout_window_metrics,holdout_sample_metrics, ...
        holdout_model_names,"Holdout final test: "+holdout_test_name);
end
fprintf('\n內部驗證設定\n');
disp(holdout_selected_settings(:,{'WS','SP','overlap_actual','accuracy','macro_f1','boundary'}));
fprintf('\n視窗測試\n'); disp(holdout_window_metrics);
fprintf('\n逐樣本測試（離線）\n'); disp(holdout_sample_metrics);
fprintf('\n耗時（秒）與 XGBoost 一致性\n'); disp(holdout_model_timing);
fprintf('內部驗證只用 14 次訓練試驗；最後測試未調參。90%% 是目標，不保證達成。\n');
clear h_train_ids h_order h_g h_i h_m h_timer h_fit_times h_samples;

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
