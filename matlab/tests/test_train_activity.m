function tests=test_train_activity
tests=functiontests(localfunctions);
end

function setup(testCase)
testCase.TestData.root=string(tempname); mkdir(testCase.TestData.root);
testCase.TestData.visible=get(groot,'DefaultFigureVisible');
set(groot,'DefaultFigureVisible','off');
evalin('base','clear;');
copyfile(fullfile(fileparts(fileparts(mfilename('fullpath'))),'train_activity.m'),testCase.TestData.root);
rng(23);
inputs=struct();
for subject=[1 30 47]
    for trial=1:2
        n=635; sequence=(0:n-1)';
        labels=[zeros(200,1);ones(200,1);8*ones(n-400,1)];
        axes=randn(n,6)*.3+labels*(.2:.2:1.2)+subject/100+trial/50;
        name=sprintf('subject%02d_trial%02d',subject,trial);
        data=table(repmat(string(name),n,1),sequence,1700000000+sequence/60,100+sequence/60, ...
            axes(:,1),axes(:,2),axes(:,3),axes(:,4),axes(:,5),axes(:,6),labels, ...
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

function testFeaturesFoldsPredictionsAndNoWrites(testCase)
root=testCase.TestData.root;
before=dir(root);
evalin('base',sprintf('run(''%s'');',fullfile(root,'train_activity.m')));
after=dir(root);
verifyEqual(testCase,{after.name},{before.name});
verifyEqual(testCase,[after.bytes],[before.bytes]);
FT=evalin('base','FT_GT'); index=evalin('base','window_index');
verifySize(testCase,FT,[66 37]);
verifyEqual(testCase,index.start_row,repmat((1:50:501)',6,1));
verifyEqual(testCase,index.end_row,index.start_row+99);
verifyEqual(testCase,evalin('base','subject_ids'),[1;30;47]);
models=evalin('base','models');
winPred=evalin('base','window_predictions');
samplePred=evalin('base','sample_predictions');
windowC=evalin('base','WindowConfusionMatrix');
sampleC=evalin('base','SampleConfusionMatrix');
windowAll=evalin('base','WindowOverallConfusionMatrix');
sampleAll=evalin('base','SampleOverallConfusionMatrix');
verifySize(testCase,windowC,[9 9 3 3]);
verifyEqual(testCase,evalin('base','data_traintest_matrix'),index.subject);
subjects=[1 30 47]; names=string(fieldnames(testCase.TestData.inputs));
for fold=1:3
    train=index.subject~=subjects(fold);
    verifyEqual(testCase,models{fold,1}.Mu,mean(FT(train,1:36),1),'AbsTol',1e-12);
    verifyEqual(testCase,size(models{fold,1}.X,1),sum(train));
    for m=1:3
        column=["KNN","DT","NB"]; held=index.subject==subjects(fold);
        expected=accumarray([winPred.activity_id(held)+1,winPred.(column(m))(held)+1],1,[9 9]);
        verifyEqual(testCase,windowC(:,:,fold,m),expected);
    end
end
for i=1:numel(names)
    source=testCase.TestData.inputs.(names(i));
    verifyEqual(testCase,evalin('base',char(names(i))),source); % 輸入沒有被改寫
    trialFT=evalin('base',char("FT_GT_"+names(i)));
    for k=1:6
        values=source{1:100,k+4};
        verifyEqual(testCase,trialFT(1,(k-1)*6+(1:6)), ...
            [mean(values) std(values) max(values) min(values) range(values) var(values)]);
    end
    verifyEqual(testCase,trialFT(1,37),mode(source.activity_id(1:100)));
    verifyGreaterThan(testCase,evalin('base',sprintf('training_summary.effective_hz(%d)',i)),59.99);
    pred=evalin('base',char("prediction_"+names(i)));
    verifyEqual(testCase,height(pred),height(source));
    verifyEqual(testCase,pred.activity_id,source.activity_id);
    rows=find(index.workspace_name==names(i));
    owner=min(floor(((1:height(source))'-1)/50)+1,length(rows));
    for column=["KNN","DT","NB"]
        expected=winPred.(column)(rows(owner));
        verifyEqual(testCase,pred.(column),expected); % 後窗覆蓋、尾段延續最後預測
    end
    verifyEqual(testCase,pred,samplePred{i});
end
for m=1:3
    verifyEqual(testCase,windowAll(:,:,m),sum(windowC(:,:,:,m),3));
    verifyEqual(testCase,sampleAll(:,:,m),sum(sampleC(:,:,:,m),3));
    verifyEqual(testCase,sum(windowAll(:,:,m),'all'),66);
    verifyEqual(testCase,sum(sampleAll(:,:,m),'all'),6*635);
end
metrics=evalin('base','window_metrics'); perClass=evalin('base','window_per_class');
verifyEqual(testCase,height(metrics),12);
verifyTrue(testCase,all(isnan(perClass.sensitivity(perClass.activity_id==2))));
verifyTrue(testCase,all(isnan(perClass.precision(perClass.activity_id==2))));
for m=1:3
    C=windowAll(:,:,m);
    verifyEqual(testCase,metrics.accuracy(9+m),sum(diag(C))/sum(C,'all'));
    expectedF1=2*diag(C)./(sum(C,2)+sum(C,1)');
    verifyEqual(testCase,metrics.macro_f1(9+m),mean(expectedF1,'omitnan'));
    verifyEqual(testCase,metrics.macro_recall(9+m),metrics.macro_sensitivity(9+m));
end
verifyEqual(testCase,numel(findall(groot,'Type','figure')),9);
end

function testSkippedInputsAndReproducibleRerun(testCase)
source=testCase.TestData.inputs.subject01_trial01;
assignin('base','subject01_trial03',source([],:));
assignin('base','subject01_trial04',source(1:50,:));
source.activity_id(1)=99;
assignin('base','subject01_trial05',source);
script=fullfile(testCase.TestData.root,'train_activity.m');
evalin('base',sprintf('run(''%s'');',script));
summary=evalin('base','training_summary');
verifyEqual(testCase,summary.status(3:5),["skipped";"skipped";"error"]);
verifySize(testCase,evalin('base','FT_GT_subject01_trial03'),[0 37]);
verifyFalse(testCase,evalin('base','exist(''prediction_subject01_trial03'',''var'')')==1);
first=evalin('base','window_predictions');
evalin('base',sprintf('run(''%s'');',script));
verifyEqual(testCase,evalin('base','window_predictions'),first);
verifyEqual(testCase,numel(findall(groot,'Type','figure')),9);
end

function testPhoneExportAndImport(testCase)
root=testCase.TestData.root;
export_path=fullfile(root,'phone.json'); result_path=fullfile(root,'result.json');
previous_export=getenv('ACTIVITY_PHONE_EXPORT'); previous_import=getenv('ACTIVITY_PHONE_IMPORT');
cleanup=onCleanup(@()restoreEnvironment(previous_export,previous_import)); %#ok<NASGU>
setenv('ACTIVITY_PHONE_EXPORT',export_path); setenv('ACTIVITY_PHONE_IMPORT','');
script=fullfile(root,'train_activity.m');
evalin('base',sprintf('run(''%s'');',script));
envelope=jsondecode(fileread(export_path)); payload=jsondecode(envelope.payload);
verifyEqual(testCase,payload.version,1);
verifyEqual(testCase,strlength(string(envelope.sha256)),64);
verifyEqual(testCase,numel(payload.trials),6);
verifyEqual(testCase,payload.trials(1).rows,testCase.TestData.inputs.subject01_trial01{:,2:11});
FT=evalin('base','FT_GT'); index=evalin('base','window_index');
verifyEqual(testCase,payload.reference.features,FT(:,1:36),'AbsTol',1e-10);
windows=repmat(struct('subject',0,'trial_index',0,'start_row',0,'end_row',0,'gt',0,'features',[]),height(index),1);
for i=1:height(index)
    windows(i)=struct('subject',index.subject(i),'trial_index',index.trial_index(i), ...
        'start_row',index.start_row(i),'end_row',index.end_row(i),'gt',FT(i,37),'features',FT(i,1:36));
end
window_cells=num2cell(windows);
window_cells{end}=orderfields(window_cells{end},flipud(fieldnames(window_cells{end})));
phone=struct('version',1,'dataset_id',envelope.sha256,'predictions',payload.reference.predictions, ...
    'sample_predictions',payload.reference.sample_predictions,'windows',{window_cells});
fid=fopen(result_path,'w'); fprintf(fid,'%s',jsonencode(phone)); fclose(fid);
setenv('ACTIVITY_PHONE_IMPORT',result_path);
evalin('base',sprintf('run(''%s'');',script));
comparison=evalin('base','phone_comparison');
verifyTrue(testCase,all(comparison.parity_passed));
verifyEqual(testCase,comparison.window_difference,zeros(4,1));
verifyEqual(testCase,comparison.sample_difference,zeros(4,1));
end

function restoreEnvironment(export_value,import_value)
setenv('ACTIVITY_PHONE_EXPORT',export_value);setenv('ACTIVITY_PHONE_IMPORT',import_value);
end
