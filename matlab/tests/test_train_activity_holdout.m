function tests=test_train_activity_holdout
% 暫存資料測試；不使用真實受試者檔案，不修改原始 LOSO script。
tests=functiontests(localfunctions);
end

function setup(testCase)
root=string(tempname); mkdir(root);
testCase.TestData.root=root;
testCase.TestData.visible=get(groot,'DefaultFigureVisible');
set(groot,'DefaultFigureVisible','off');
evalin('base','clear;');
copyfile(fullfile(fileparts(fileparts(mfilename('fullpath'))),'train_activity_holdout.m'),root);
rng(23);
inputs=struct();
for subject=[1 30 47]
    for trial=1:5
        n=635; sequence=(100:100+n-1)';
        labels=[zeros(200,1);ones(200,1);8*ones(n-400,1)];
        values=randn(n,6)*.3+labels*(.2:.2:1.2)+subject/100+trial/50;
        name=sprintf('subject%02d_trial%02d',subject,trial);
        data=table(repmat(string(name),n,1),sequence,1700000000+sequence/60,100+sequence/60, ...
            values(:,1),values(:,2),values(:,3),values(:,4),values(:,5),values(:,6),labels, ...
            'VariableNames',{'session_id','sequence','timestamp_unix_s','watch_uptime_s', ...
            'ax_m_s2','ay_m_s2','az_m_s2','gx_deg_s','gy_deg_s','gz_deg_s','activity_id'});
        inputs.(name)=data;
        assignin('base',name,data);
    end
end
testCase.TestData.inputs=inputs;
end

function teardown(testCase)
close all;
set(groot,'DefaultFigureVisible',testCase.TestData.visible);
evalin('base','clear;');
rmdir(testCase.TestData.root,'s');
end

function testSplitFeaturesPredictionsMetricsAndPreservation(testCase)
root=testCase.TestData.root;
before=dir(root);
assignin('base','FT_GT',12345); assignin('base','models',{'LOSO sentinel'});
assignin('base','window_metrics',"LOSO metrics sentinel");
runHoldout(root);
after=dir(root);
verifyEqual(testCase,{after.name},{before.name}); verifyEqual(testCase,[after.bytes],[before.bytes]);
verifyEqual(testCase,evalin('base','FT_GT'),12345);
verifyEqual(testCase,evalin('base','models'),{'LOSO sentinel'});
verifyEqual(testCase,evalin('base','window_metrics'),"LOSO metrics sentinel");
split=evalin('base','holdout_split'); index=evalin('base','holdout_window_index');
FT=evalin('base','holdout_FT_GT'); models=evalin('base','holdout_models');
win=evalin('base','holdout_window_predictions'); pred=evalin('base','holdout_prediction');
train=evalin('base','holdout_train_mask'); test=evalin('base','holdout_test_mask');
verifyEqual(testCase,height(split),15); verifyEqual(testCase,sum(split.is_test),1);
verifyEqual(testCase,sum(~split.is_test),14);
verifySize(testCase,FT,[165 37]);
verifyFalse(testCase,any(train & test)); verifyTrue(testCase,all(train | test));
verifyEqual(testCase,numel(unique(index.workspace_name(train))),14);
verifyEqual(testCase,numel(unique(index.workspace_name(test))),1);
verifyEqual(testCase,index.start_row,repmat((1:50:501)',15,1));
verifyEqual(testCase,index.end_row,index.start_row+99);
verifyEqual(testCase,models{1}.Mu,mean(FT(train,1:36),1),'AbsTol',1e-12);
verifyEqual(testCase,models{1}.Sigma,std(FT(train,1:36),0,1),'AbsTol',1e-12);
verifyEqual(testCase,size(models{1}.X,1),sum(train));
for i=1:15
    source=testCase.TestData.inputs.(split.workspace_name(i));
    verifyEqual(testCase,evalin('base',char(split.workspace_name(i))),source);
    rows=find(index.workspace_name==split.workspace_name(i));
    for k=1:6
        x=source{1:100,k+4};
        verifyEqual(testCase,FT(rows(1),(k-1)*6+(1:6)),[mean(x) std(x) max(x) min(x) range(x) var(x)]);
    end
    verifyEqual(testCase,FT(rows(1),37),mode(source.activity_id(1:100)));
    verifyEqual(testCase,FT(rows(2),37),0); % 51:150 完整 idle，沒有跨試驗
end
source=testCase.TestData.inputs.(split.workspace_name(split.is_test));
verifyEqual(testCase,pred.sequence,source.sequence);
verifyEqual(testCase,pred.timestamp_unix_s,source.timestamp_unix_s);
verifyEqual(testCase,pred.activity_id,source.activity_id);
verifyEqual(testCase,height(pred),635);
owner=min(floor(((1:height(source))'-1)/50)+1,height(win));
wc=evalin('base','holdout_window_confusion'); sc=evalin('base','holdout_sample_confusion');
wm=evalin('base','holdout_window_metrics'); sm=evalin('base','holdout_sample_metrics');
per=evalin('base','holdout_window_per_class');
columns=["KNN","DT","NB"];
for m=1:3
    verifyEqual(testCase,pred.(columns(m)),win.(columns(m))(owner));
    expected=accumarray([win.activity_id+1 win.(columns(m))+1],1,[9 9]);
    verifyEqual(testCase,wc(:,:,m),expected);
    expectedSamples=accumarray([source.activity_id+1 pred.(columns(m))+1],1,[9 9]);
    verifyEqual(testCase,sc(:,:,m),expectedSamples);
    verifyEqual(testCase,wm.accuracy(m),trace(expected)/sum(expected,'all'));
    verifyEqual(testCase,sm.accuracy(m),trace(expectedSamples)/635);
    f1=2*diag(expected)./(sum(expected,2)+sum(expected,1)');
    verifyEqual(testCase,wm.macro_f1(m),mean(f1,'omitnan'));
end
verifyTrue(testCase,all(isnan(per.f1(per.activity_id==2))));
verifyEqual(testCase,numel(findall(groot,'Type','figure')),3);
end

function testReproducibleAndDifferentSeed(testCase)
root=testCase.TestData.root;
runHoldout(root);
first=evalin('base','holdout_split'); predicted=evalin('base','holdout_window_predictions');
runHoldout(root);
verifyEqual(testCase,evalin('base','holdout_split'),first);
verifyEqual(testCase,evalin('base','holdout_window_predictions'),predicted);
script=fullfile(root,'train_activity_holdout.m'); text=fileread(script);
text=replace(text,'holdout_RandomSeed = 0;','holdout_RandomSeed = 1;');
fid=fopen(script,'w'); fprintf(fid,'%s',text); fclose(fid);
runHoldout(root);
second=evalin('base','holdout_split');
verifyNotEqual(testCase,find(second.is_test),find(first.is_test));
verifyEqual(testCase,sum(second.is_test),1);
end

function testMissingAndInvalidTrialStop(testCase)
root=testCase.TestData.root;
evalin('base','clear subject01_trial01;');
verifyError(testCase,@()runHoldout(root),'holdout:TrialCount');
assignin('base','subject01_trial01',testCase.TestData.inputs.subject01_trial01([],:));
verifyError(testCase,@()runHoldout(root),'holdout:InvalidTrial');
data=testCase.TestData.inputs.subject01_trial01;
data.activity_id(1)=99;
assignin('base','subject01_trial01',data);
verifyError(testCase,@()runHoldout(root),'holdout:InvalidTrial');
data=testCase.TestData.inputs.subject01_trial01;
data.timestamp_unix_s(2)=data.timestamp_unix_s(1);
assignin('base','subject01_trial01',data);
verifyError(testCase,@()runHoldout(root),'holdout:InvalidTrial');
end

function runHoldout(root)
evalin('base',sprintf('run(''%s'');',fullfile(root,'train_activity_holdout.m')));
end
