function tests=test_train_activity
tests=functiontests(localfunctions);
end

function setup(testCase)
root=string(tempname); mkdir(root);
testCase.TestData.root=root;
testCase.TestData.visible=get(groot,'DefaultFigureVisible');
set(groot,'DefaultFigureVisible','off'); evalin('base','clear;');
source=fullfile(fileparts(fileparts(mfilename('fullpath'))),'train_activity.m');
text=fileread(source);
% 小資料測試縮減候選及樹數；真實 15 試驗另以完整預設實跑。
text=replace(text,'[60 90 120 150 180]','[60 90]');
text=replace(text,'[0 0.50 0.75]','[0 0.50]');
text=replace(text,"'NumLearningCycles',100","'NumLearningCycles',5");
fid=fopen(fullfile(root,'train_activity.m'),'w'); fprintf(fid,'%s',text); fclose(fid);
rng(23); inputs=struct();
for subject=[1 30 47]
    for trial=1:2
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

function testNestedLosoAndPooledPredictions(testCase)
root=testCase.TestData.root; before=dir(root); runScript(root); after=dir(root);
verifyEqual(testCase,{after.name},{before.name}); verifyEqual(testCase,[after.bytes],[before.bytes]);
validation=evalin('base','validation_split'); folds=evalin('base','fold_features');
selected=evalin('base','selected_settings'); survey=evalin('base','survey_results');
win=evalin('base','window_predictions'); FT=evalin('base','FT_GT');
WC=evalin('base','WindowConfusionMatrix'); SC=evalin('base','SampleConfusionMatrix');
wa=evalin('base','WindowOverallConfusionMatrix'); sa=evalin('base','SampleOverallConfusionMatrix');
samples=evalin('base','sample_predictions'); names=evalin('base','trial_names');
verifySize(testCase,WC,[9 9 3 6]); verifyEqual(testCase,height(selected),3);
verifyEqual(testCase,size(FT,1),height(win)); verifyEqual(testCase,FT(:,end),win.activity_id);
for f=1:3
    split=validation(validation.outer_fold==f,:); ff=folds{f};
    testSubjects=unique(ff.window_index.subject(ff.is_test));
    verifyFalse(testCase,any(ismember(ff.window_index.subject(ff.is_train),testSubjects)));
    verifyEqual(testCase,split.inner_fold(split.is_outer_test),zeros(2,1));
    for i=find(~split.is_outer_test)'
        subject=split.subject(i);
        verifyEqual(testCase,numel(unique(split.inner_fold(split.subject==subject))),1);
    end
    candidates=survey(survey.outer_fold==f,:);
    for j=1:height(candidates)
        details=candidates.inner_details{j};
        for g=1:numel(details)
            verifyFalse(testCase,any(ismember(split.subject(details(g).train_trials),split.subject(details(g).validation_trials))));
            verifyFalse(testCase,any(ismember(find(split.is_outer_test),[details(g).train_trials details(g).validation_trials])));
        end
    end
    verifyEqual(testCase,selected.accuracy(f),max(candidates.accuracy));
    verifyEqual(testCase,unique(ff.window_index.WS),selected.WS(f));
    for i=find(split.is_outer_test)'
        ft=evalin('base',char("FT_GT_"+names(i)));
        verifyEqual(testCase,ft,ff.FT_GT(ff.window_index.trial_index==i,:));
    end
end
models=["RF","AdaBoost","DT","NB","SVM","XGBoost"];
for m=1:numel(models)
    verifyEqual(testCase,wa(:,:,m),sum(WC(:,:,:,m),3));
    verifyEqual(testCase,sa(:,:,m),sum(SC(:,:,:,m),3));
    expected=accumarray([win.activity_id+1,win.(models(m))+1],1,[9 9]);
    verifyEqual(testCase,wa(:,:,m),expected);
    expected=zeros(9);
    for i=1:numel(samples)
        d=testCase.TestData.inputs.(names(i));
        verifyEqual(testCase,samples{i}.activity_id,d.activity_id);
        verifyEqual(testCase,samples{i}.sequence,d.sequence);
        expected=expected+accumarray([d.activity_id+1,samples{i}.(models(m))+1],1,[9 9]);
    end
    verifyEqual(testCase,sa(:,:,m),expected);
end
verifyEqual(testCase,numel(findall(groot,'Tag','CM_GT')),6*6*2);
verifyEqual(testCase,numel(findall(groot,'Type','figure')),18);
end

function testPhoneFailsBeforeTraining(testCase)
previous=getenv('ACTIVITY_PHONE_EXPORT'); cleanup=onCleanup(@()setenv('ACTIVITY_PHONE_EXPORT',previous)); %#ok<NASGU>
setenv('ACTIVITY_PHONE_EXPORT','not-written.json');
verifyError(testCase,@()runScript(testCase.TestData.root),'activity:PhoneCompatibility');
verifyFalse(testCase,isfile(fullfile(testCase.TestData.root,'not-written.json')));
end

function runScript(root)
evalin('base',sprintf('run(''%s'');',fullfile(root,'train_activity.m')));
end
