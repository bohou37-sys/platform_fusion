function verdict = classify_mda_tuple_truth(tupleTruthId, ...
    trackTruthId, selected, isMissTuple)
%CLASSIFY_MDA_TUPLE_TRUTH 离线判定MDA候选或最终元组的真值一致性。
% 本函数只用于融合完成后的诊断显示，不能参与波门、代价或求解。
if nargin < 3 || isempty(selected)
    selected = false;
end
if nargin < 4 || isempty(isMissTuple)
    isMissTuple = isempty(tupleTruthId);
end
tupleTruthId = double(tupleTruthId(:))';
knownTruth = tupleTruthId(isfinite(tupleTruthId) & tupleTruthId > 0);
unknownCount = numel(tupleTruthId) - numel(knownTruth);
uniqueTruth = unique(knownTruth);
trackTruthKnown = isnumeric(trackTruthId) && isscalar(trackTruthId) && ...
    isfinite(trackTruthId) && trackTruthId > 0;

verdict = struct('code', 0, 'label', '未知', ...
    'reason', '缺少可用于离线判定的真值', ...
    'tupleTruthId', uniqueTruth, 'selected', logical(selected));
if isMissTuple
    if selected
        verdict.code = -2;
        verdict.label = '漏检';
        verdict.reason = '最终选择了漏检元组';
    else
        verdict.label = '候选漏检';
        verdict.reason = '该候选不使用任何量测';
    end
    return;
end
if numel(uniqueTruth) > 1
    verdict.code = -1;
    verdict.label = selected_label(selected, '错误', '候选冲突');
    verdict.reason = '元组内不同传感器报告属于不同真值目标';
    return;
end
if isempty(uniqueTruth) || unknownCount > 0
    verdict.label = selected_label(selected, '未知', '候选未知');
    verdict.reason = '元组中存在没有仿真真值标记的报告';
    return;
end
if ~trackTruthKnown
    verdict.label = selected_label(selected, '未知', '候选未知');
    verdict.reason = '平台航迹尚无可用的全程主导真值';
    return;
end
if uniqueTruth == trackTruthId
    verdict.code = 1;
    verdict.label = selected_label(selected, '正确', '候选一致');
    verdict.reason = '元组真值与平台航迹全程主导真值一致';
else
    verdict.code = -1;
    verdict.label = selected_label(selected, '错误', '候选冲突');
    verdict.reason = sprintf('元组真值T%d与航迹参考真值T%d不一致', ...
        uniqueTruth, trackTruthId);
end
end

function label = selected_label(selected, selectedText, candidateText)
if selected
    label = selectedText;
else
    label = candidateText;
end
end
