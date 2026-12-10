function tests=test_train_activity_holdout
tests=functiontests(localfunctions);
end

function setup(testCase)
root=string(tempname); mkdir(root);
testCase.TestData.root=root;
testCase.TestData.visible=get(groot,'DefaultFigureVisible');
set(groot,'DefaultFigureVisible','off'); evalin('base','clear;');
source=fullfile(fileparts(fileparts(mfilename('fullpath'))),'train_activity_holdout.m');
text=fileread(source);
% 小資料測試縮減候選及樹數；真實 15 試驗另以完整預設實跑。
text=replace(text,'[60 90 120 150 180]','[60 90]');
text=replace(text,'[0 0.50 0.75]','[0 0.50]');
text=replace(text,"'NumLearningCycles',100","'NumLearningCycles',5");
fid=fopen(fullfile(root,'train_activity_holdout.m'),'w'); fprintf(fid,'%s',text); fclose(fid);
rng(23); inputs=struct();
for subject=[1 30 47]
    for trial=1:5
        n=335; sequence=(100:100+n-1)';
        labels=[zeros(120,1);ones(100,1);8*ones(n-220,1)];
        values=randn(n,6)*.3+labels*(.2:.2:1.2)+subject/100+trial/50;
        name=sprintf('subject%02d_trial%02d',subject,trial);
        data=table(repmat(string(name),n,1),sequence,1700000000+sequence/60,100+sequence/60, ...
            values(:,1),values(:,2),values(:,3),values(:,4),values(:,5),values(:,6),labels, ...
            'VariableNames',{'session_id','sequence','timestamp_unix_s','watch_uptime_s', ...
            'ax_m_s2','ay_m_s2','az_m_s2','gx_deg_s','gy_deg_s','gz_deg_s','activity_id'});
        inputs.(name)=data; assignin('base',name,data);
    end
end
testCase.TestData.inputs=inputs;
% 暫存函式僅作 local helper 的測試入口，使用被測 script 的原始函式。
helper=extractAfter(string(text),'%% 小函式：讀取驗證、切窗、內部驗證搜尋、分類與圖形');
wrapper="function varargout=activity_test_helpers(action,varargin)"+newline+ ...
    "switch action"+newline+ ...
    "case 'select', [varargout{1:nargout}]=chooseSetting(varargin{:});"+newline+ ...
    "case 'survey', [varargout{1:nargout}]=surveyWindows(varargin{:});"+newline+ ...
    "case 'empty', varargout{1}=emptySurvey();"+newline+ ...
    "case 'score', [varargout{1:nargout}]=scoreMatrix(varargin{:});"+newline+ ...
    "case 'features', [varargout{1:nargout}]=makeWindows(varargin{:});"+newline+ ...
    "case 'names', varargout{1}=featureNames();"+newline+ ...
    "case 'fit', varargout{1}=fitActivityModel(varargin{:});"+newline+ ...
    "case 'predict', [varargout{1:nargout}]=predictActivityModel(varargin{:});"+newline+ ...
    "case 'environment', varargout{1}=checkXGBoost(varargin{:});"+newline+ ...
    "end"+newline+"end"+newline+helper;
fid=fopen(fullfile(root,'activity_test_helpers.m'),'w'); fprintf(fid,'%s',wrapper); fclose(fid);
addpath(root);
end

function teardown(testCase)
close all; set(groot,'DefaultFigureVisible',testCase.TestData.visible);
evalin('base','clear;'); clear activity_test_helpers;
rmpath(testCase.TestData.root); rmdir(testCase.TestData.root,'s');
end

function testNestedSplitFeaturesMetricsAndPlots(testCase)
root=testCase.TestData.root; before=dir(root);
assignin('base','FT_GT',12345); assignin('base','models',{'LOSO sentinel'});
runScript(root); after=dir(root);
verifyEqual(testCase,{after.name},{before.name}); verifyEqual(testCase,[after.bytes],[before.bytes]);
verifyEqual(testCase,evalin('base','FT_GT'),12345); verifyEqual(testCase,evalin('base','models'),{'LOSO sentinel'});
verifyEqual(testCase,evalin('base','holdout_test_name'),"subject47_trial03");
split=evalin('base','holdout_split'); validation=evalin('base','holdout_validation_split');
verifyEqual(testCase,sum(split.is_test),1); verifyEqual(testCase,sum(~split.is_test),14);
verifyEqual(testCase,validation.inner_fold(validation.is_outer_test),0);
verifyEqual(testCase,unique(validation.inner_fold(~validation.is_outer_test)),[1;2;3]);
survey=evalin('base','holdout_survey_results'); best=evalin('base','holdout_selected_settings');
verifyTrue(testCase,all(survey.status=="success"));
verifyEqual(testCase,height(unique(survey(:,{'WS','SP'}),'rows')),height(survey));
verifyEqual(testCase,survey.SP,max(1,round(survey.WS.*(1-survey.overlap_requested))));
verifyEqual(testCase,survey.overlap_actual,1-survey.SP./survey.WS);
verifyTrue(testCase,all(ismember(survey.WS(survey.stage=="coarse"),[60 90])));
verifyEqual(testCase,unique(survey.WS(survey.stage=="fine")),75);
verifyEqual(testCase,best.accuracy,max(survey.accuracy));
verifyEqual(testCase,best.boundary,ismember(best.WS,[60 90]));
for i=1:height(survey)
    details=survey.inner_details{i}; combined=zeros(9);
    for g=1:numel(details)
        verifyFalse(testCase,any(ismember(details(g).train_trials,details(g).validation_trials)));
        verifyFalse(testCase,ismember(find(split.is_test),[details(g).train_trials details(g).validation_trials]));
        verifyEqual(testCase,numel([details(g).train_trials details(g).validation_trials]),14);
        combined=combined+details(g).confusion;
    end
    verifyEqual(testCase,combined,survey.confusion{i});
    verifyEqual(testCase,survey.accuracy(i),trace(combined)/sum(combined,'all'));
end
FT=evalin('base','holdout_FT_GT'); index=evalin('base','holdout_window_index');
verifyEqual(testCase,size(FT,2),65);
for i=1:15
    data=testCase.TestData.inputs.(split.workspace_name(i)); rows=find(index.trial_index==i);
    verifyEqual(testCase,index.start_row(rows),(1:best.SP:height(data)-best.WS+1)');
    verifyEqual(testCase,index.end_row(rows),index.start_row(rows)+best.WS-1);
    verifyEqual(testCase,evalin('base',char(split.workspace_name(i))),data);
    w=rows(1); rangeRows=index.start_row(w):index.end_row(w);
    signals=data{rangeRows,5:10};
    signals=[signals,sqrt(sum(signals(:,1:3).^2,2)),sqrt(sum(signals(:,4:6).^2,2))];
    for k=1:8
        x=signals(:,k);
        verifyEqual(testCase,FT(w,(k-1)*8+(1:8)), ...
            [mean(x) std(x) var(x) max(x) min(x) range(x) kurtosis(x,1) skewness(x,1)]);
    end
    gt=data.activity_id(rangeRows);
    verifyEqual(testCase,FT(w,end),mode(gt));
    verifyEqual(testCase,index.gt_purity(w),mean(gt==mode(gt)));
    verifyEqual(testCase,index.gt_transitions(w),sum(diff(gt)~=0));
end
checkEvaluation(testCase,'holdout_');
verifyEqual(testCase,numel(findall(groot,'Type','figure')),6);
end

function testOuterTestCannotSelectParameters(testCase)
root=testCase.TestData.root; runScript(root);
first=evalin('base','holdout_survey_results'); chosen=evalin('base','holdout_selected_settings');
name=evalin('base','holdout_test_name'); data=testCase.TestData.inputs.(name);
data{:,5:10}=data{:,5:10}+1000; data.activity_id(:)=4;
assignin('base',char(name),data);
runScript(root); second=evalin('base','holdout_survey_results');
columns={'WS','SP','accuracy','macro_f1','confusion','inner_details'};
verifyEqual(testCase,first(:,columns(1:5)),second(:,columns(1:5)));
verifyEqual(testCase,evalin('base','holdout_selected_settings.WS'),chosen.WS);
verifyEqual(testCase,evalin('base','holdout_selected_settings.SP'),chosen.SP);
end

function testInvalidDataAndMissingTrialStop(testCase)
root=testCase.TestData.root;
evalin('base','clear subject01_trial01;');
verifyError(testCase,@()runScript(root),'activity:TrialCount');
d=testCase.TestData.inputs.subject01_trial01;
assignin('base','subject01_trial01',d(1:50,:));
verifyError(testCase,@()runScript(root),'activity:InvalidTrial');
d.activity_id(1)=99; assignin('base','subject01_trial01',d);
verifyError(testCase,@()runScript(root),'activity:InvalidTrial');
end

function testTieNaNAndRoundedOverlap(testCase)
r=activity_test_helpers('empty');
r(1,:)={1,"coarse",90,45,.5,.5,1.5,.75,.8,.7,0,0,"success","",{eye(9)},{struct([])}};
r(2,:)=r(1,:); r.WS(2)=60; r.SP(2)=60; r.overlap_requested(2)=0; r.overlap_actual(2)=0;
r(3,:)=r(1,:); r.WS(3)=75; r.SP(3)=38; r.overlap_actual(3)=1-38/75;
best=activity_test_helpers('select',r); verifyEqual(testCase,best.WS,60);
r(4,:)=r(2,:); r.SP(4)=30; r.overlap_requested(4)=.5; r.overlap_actual(4)=.5;
best=activity_test_helpers('select',r); verifyEqual(testCase,best.overlap_requested,0);
r.macro_f1(3)=.9; best=activity_test_helpers('select',r); verifyEqual(testCase,best.WS,75);
r.accuracy(1)=.9; best=activity_test_helpers('select',r); verifyEqual(testCase,best.WS,90);
C=zeros(9); C(2,3)=2;
[metric,per]=activity_test_helpers('score',C,"test",1,"RF");
verifyEqual(testCase,metric.accuracy,0); verifyEqual(testCase,per.f1(2),0);
verifyTrue(testCase,isnan(per.precision(2))); verifyTrue(testCase,isnan(per.f1(9)));
end

function testConstantFeaturesAndXGBoostLabelMap(testCase)
% 原始活動 ID 不連續，匯入後必須還原成 0、1、8，不能誤用編碼 0、1、2。
root=testCase.TestData.root; before=dir(root);
environment=activity_test_helpers('environment',fullfile(getenv('HOME'),'.venvs','smoking-matlab','bin','python'));
verifyTrue(testCase,startsWith(environment.xgboost,"3.1."));
d=testCase.TestData.inputs.subject01_trial01;
info=table(1,1,1,"subject01_trial01",'VariableNames',{'trial_index','subject','trial','workspace_name'});
d{:,5:10}=repmat(1:6,height(d),1);
[FT,index,warnings]=activity_test_helpers('features',{d},info,1,60,30,1);
verifySize(testCase,FT,[height(index),65]);
verifyEqual(testCase,height(warnings),height(index)*8);
verifyEqual(testCase,FT(:,7:8:64),zeros(height(index),8));
verifyEqual(testCase,FT(:,8:8:64),zeros(height(index),8));
verifyEqual(testCase,FT(1,49),sqrt(14),'AbsTol',1e-14); verifyEqual(testCase,FT(1,57),sqrt(77),'AbsTol',1e-14);
names=activity_test_helpers('names');
verifyEqual(testCase,names(1:8),"ax_m_s2_"+["mean","std","var","max","min","range","kurtosis","skewness"]);
verifyEqual(testCase,names([49 57 64]),["Racc_mean","Rav_mean","Rav_skewness"]);
original=testCase.TestData.inputs.subject01_trial01;
[FT,~,warnings]=activity_test_helpers('features',{original},info,1,60,30,1);
verifyEmpty(testCase,warnings);
model=activity_test_helpers('fit',FT(:,1:end-1),FT(:,end),"XGBoost",42);
[pred,parity]=activity_test_helpers('predict',model,FT(:,1:end-1));
verifyEqual(testCase,model.ClassNames,[0;1;8]); verifyTrue(testCase,all(ismember(pred,[0 1 8])));
verifyEqual(testCase,parity.python_mismatches,0);
% 缺少類別也固定為 9x9 混淆矩陣；無測試資料參與 fit。
C=confusionmat(FT(:,end),pred,'Order',0:8); verifySize(testCase,C,[9 9]);
verifyEqual(testCase,dir(root),before);
verifyError(testCase,@()activity_test_helpers('environment',fullfile(root,'missing-python')),'activity:XGBoostEnvironment');
end

function checkEvaluation(testCase,prefix)
win=evalin('base',char(prefix+"window_predictions")); pred=evalin('base',char(prefix+"prediction"));
wc=evalin('base',char(prefix+"window_confusion")); sc=evalin('base',char(prefix+"sample_confusion"));
wm=evalin('base',char(prefix+"window_metrics")); segments=evalin('base',char(prefix+"error_segments"));
models=evalin('base',char(prefix+"models")); names=["RF","AdaBoost","DT","NB","SVM","XGBoost"];
sourceName=evalin('base',char(prefix+"test_name")); source=testCase.TestData.inputs.(sourceName);
verifyEqual(testCase,pred.sequence,source.sequence); verifyEqual(testCase,pred.timestamp_unix_s,source.timestamp_unix_s);
verifySize(testCase,wc,[9 9 6]); verifyEqual(testCase,numel(models),6);
verifyEqual(testCase,string(wm.model),names');
for m=1:numel(names)
    expected=accumarray([win.activity_id+1,win.(names(m))+1],1,[9 9]);
    verifyEqual(testCase,wc(:,:,m),expected);
    expected=accumarray([pred.activity_id+1,pred.(names(m))+1],1,[9 9]);
    verifyEqual(testCase,sc(:,:,m),expected);
    sample=NaN(height(pred),1);
    for w=1:height(win), sample(win.start_row(w):win.end_row(w))=win.(names(m))(w); end
    sample(win.end_row(end)+1:end)=win.(names(m))(end);
    verifyEqual(testCase,pred.(names(m)),sample);
    verifyEqual(testCase,sum(segments.error_count(segments.model==names(m) & segments.evaluation=="window")),sum(win.activity_id~=win.(names(m))));
    verifyEqual(testCase,sum(segments.error_count(segments.model==names(m) & segments.evaluation=="sample")),sum(pred.activity_id~=pred.(names(m))));
end
for i=1:height(segments)
    row=segments(i,:);
    if row.evaluation=="window", gt=win.activity_id; prediction=win.(row.model);
    else, gt=pred.activity_id; prediction=pred.(row.model); end
    verifyTrue(testCase,all(gt(row.start_index:row.end_index)~=prediction(row.start_index:row.end_index)));
    verifyEqual(testCase,row.error_count,row.end_index-row.start_index+1);
end
lines=findall(groot,'Tag','CM_GT'); verifyEqual(testCase,numel(lines),12);
for line=lines'
    metadata=line.UserData;
    if metadata.evaluation=="window", expected=win.activity_id; else, expected=pred.activity_id; end
    verifyEqual(testCase,line.YData(:),expected);
    if metadata.evaluation=="window", times=win.start_unix_s; else, times=pred.timestamp_unix_s; end
    verifyEqual(testCase,line.XData(:),times-source.timestamp_unix_s(1));
end
lines=findall(groot,'Tag','CM_Prediction');
for line=lines'
    metadata=line.UserData;
    if metadata.evaluation=="window", expected=win.(metadata.model); else, expected=pred.(metadata.model); end
    verifyEqual(testCase,line.YData(:),expected);
    if metadata.evaluation=="window", times=win.start_unix_s; else, times=pred.timestamp_unix_s; end
    verifyEqual(testCase,line.XData(:),times-source.timestamp_unix_s(1));
end
end

function runScript(root)
evalin('base',sprintf('run(''%s'');',fullfile(root,'train_activity_holdout.m')));
end
