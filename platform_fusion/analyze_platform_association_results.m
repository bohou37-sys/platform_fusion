function analysis = analyze_platform_association_results(results)
%ANALYZE_PLATFORM_ASSOCIATION_RESULTS 汇总GUI平台级关联诊断。
%   ANALYSIS = ANALYZE_PLATFORM_ASSOCIATION_RESULTS(RESULTS) 汇总逐帧
%   传感器报告、平台航迹分配、关联候选与真值诊断，并输出整体及
%   分传感器的关联正确率统计。传感器类型顺序固定为 radar、eoir、
%   esm、iff、tcas、adsb；位置单位、速度单位和时间单位沿用输入结果。
%   正确/错误/漏关联只在仿真结束后的离线评估中借助真值判定，绝不
%   反馈至在线关联、航迹滤波或航迹管理。正确率分母排除策略过滤项；
%   已关联口径只计入可映射到真值的平台航迹，含漏关联口径另将未分配
%   的有效真值报告计入分母。历史字段缺失时按空分析结果安全返回。

sensorNames = {'radar', 'eoir', 'esm', 'iff', 'tcas', 'adsb'};
sensorNumber = numel(sensorNames);
analysis = empty_analysis(sensorNames);
history = analysis_history(results);
if isempty(history)
    return;
end

reportTime = zeros(1, 0);
reportFrame = zeros(1, 0);
reportSensor = zeros(1, 0);
reportTruth = zeros(1, 0);
reportAssignedTrack = zeros(1, 0);
reportPolicyFiltered = false(1, 0);
reportCandidateCount = zeros(1, 0);
reportBestCost = zeros(1, 0);
reportSecondBestCost = zeros(1, 0);
reportSelectedCost = zeros(1, 0);
detailFrames = repmat(detail_frame_template(), 0, 1);
frameTime = nan(1, numel(history));
frameInput = zeros(1, numel(history));
frameCandidatePairCount = zeros(1, numel(history));
frameMaximumCandidateCount = zeros(1, numel(history));
frameMdaClusterCount = zeros(1, numel(history));
frameMaximumMdaTrackCluster = zeros(1, numel(history));
framePolicyFilteredCount = zeros(1, numel(history));
policyFilterDiagnosticAvailable = false;

for historyIndex = 1:numel(history)
    frame = platform_frame(history{historyIndex});
    if isempty(frame)
        continue;
    end
    frameIndex = scalar_or(frame, 'frameIndex', historyIndex);
    timeSecond = scalar_or(frame, 'timeSecond', NaN);
    frameTime(historyIndex) = timeSecond;
    sensorId = row_or(frame, 'measurementSensorId');
    truthId = row_or(frame, 'rawTruthId');
    assignedTrackId = row_or(frame, 'assignedTrackId');
    policyFiltered = row_or(frame, 'measurementPolicyFiltered');
    if isfield(frame, 'measurementPolicyFiltered')
        policyFilterDiagnosticAvailable = true;
    end
    candidateCount = row_or(frame, 'measurementCandidateCount');
    bestCost = row_or(frame, 'measurementBestCost');
    secondBestCost = row_or(frame, 'measurementSecondBestCost');
    selectedCost = row_or(frame, 'measurementSelectedCost');
    reportNumber = max([numel(sensorId), numel(truthId), ...
        numel(assignedTrackId), numel(candidateCount), ...
        numel(policyFiltered)]);
    if reportNumber > 0
        sensorId = pad_row(sensorId, reportNumber, 0);
        truthId = pad_row(truthId, reportNumber, 0);
        assignedTrackId = pad_row(assignedTrackId, reportNumber, 0);
        policyFiltered = logical(pad_row( ...
            policyFiltered, reportNumber, 0));
        candidateCount = pad_row(candidateCount, reportNumber, 0);
        bestCost = pad_row(bestCost, reportNumber, NaN);
        secondBestCost = pad_row(secondBestCost, reportNumber, NaN);
        selectedCost = pad_row(selectedCost, reportNumber, NaN);
        reportTime = [reportTime, repmat(timeSecond, 1, reportNumber)]; %#ok<AGROW>
        reportFrame = [reportFrame, repmat(frameIndex, 1, reportNumber)]; %#ok<AGROW>
        reportSensor = [reportSensor, sensorId]; %#ok<AGROW>
        reportTruth = [reportTruth, truthId]; %#ok<AGROW>
        reportAssignedTrack = [reportAssignedTrack, assignedTrackId]; %#ok<AGROW>
        reportPolicyFiltered = [reportPolicyFiltered, ...
            policyFiltered]; %#ok<AGROW>
        reportCandidateCount = [reportCandidateCount, candidateCount]; %#ok<AGROW>
        reportBestCost = [reportBestCost, bestCost]; %#ok<AGROW>
        reportSecondBestCost = [reportSecondBestCost, secondBestCost]; %#ok<AGROW>
        reportSelectedCost = [reportSelectedCost, selectedCost]; %#ok<AGROW>
        frameInput(historyIndex) = reportNumber;
        frameMaximumCandidateCount(historyIndex) = max(candidateCount);
        framePolicyFilteredCount(historyIndex) = sum(policyFiltered);
    end

    association = struct_or(frame, 'associationDiagnostic');
    analysis.initiatedBySensor = analysis.initiatedBySensor + ...
        sensor_vector(association, 'initiatedCountBySensor', sensorNumber);
    analysis.directAssignedBySensor = analysis.directAssignedBySensor + ...
        sensor_vector(association, 'directAssignedCountBySensor', sensorNumber);
    analysis.gateRejectedBySensor = analysis.gateRejectedBySensor + ...
        sensor_vector(association, 'gateRejectedCountBySensor', sensorNumber);
    analysis.mdaRejectedBySensor = analysis.mdaRejectedBySensor + ...
        sensor_vector(association, 'mdaRejectedCountBySensor', sensorNumber);
    analysis.nearExistingSuppressedBySensor = ...
        analysis.nearExistingSuppressedBySensor + sensor_vector( ...
        association, 'nearExistingSuppressedCountBySensor', sensorNumber);
    analysis.localTrackSwitchPenaltyBySensor = ...
        analysis.localTrackSwitchPenaltyBySensor + sensor_vector( ...
        association, 'localTrackSwitchPenaltyCountBySensor', sensorNumber);
    analysis.localTrackHardRejectBySensor = ...
        analysis.localTrackHardRejectBySensor + sensor_vector( ...
        association, 'localTrackHardRejectCountBySensor', sensorNumber);
    analysis.localTrackOwnershipRejectBySensor = ...
        analysis.localTrackOwnershipRejectBySensor + sensor_vector( ...
        association, 'localTrackOwnershipRejectCountBySensor', sensorNumber);

    mda = struct_or(frame, 'mdaDiagnostic');
    frameCandidatePairCount(historyIndex) = ...
        scalar_or(mda, 'candidatePairCount', 0);
    frameMdaClusterCount(historyIndex) = scalar_or(mda, 'clusterCount', 0);
    frameMaximumMdaTrackCluster(historyIndex) = ...
        scalar_or(mda, 'maximumTrackClusterSize', 0);
    if logical_or(mda, 'captured', false) && ...
            isfield(mda, 'clusters') && ~isempty(mda.clusters)
        detail = detail_frame_template();
        detail.frameIndex = frameIndex;
        detail.timeSecond = timeSecond;
        detail.ambiguityScore = sum(max(candidateCount - 1, 0)) + ...
            frameCandidatePairCount(historyIndex) + ...
            frameMaximumMdaTrackCluster(historyIndex);
        detail.mda = mda;
        detailFrames(end + 1, 1) = detail; %#ok<AGROW>
    end
end

validSensor = reportSensor >= 1 & reportSensor <= sensorNumber;
eligibleReport = ~reportPolicyFiltered;
analysis.inputBySensor = count_by_sensor(reportSensor, validSensor, sensorNumber);
analysis.assignedBySensor = count_by_sensor(reportSensor, ...
    validSensor & reportAssignedTrack > 0, sensorNumber);
analysis.policyFilteredBySensor = count_by_sensor(reportSensor, ...
    validSensor & reportPolicyFiltered, sensorNumber);
analysis.eligibleInputBySensor = count_by_sensor(reportSensor, ...
    validSensor & eligibleReport, sensorNumber);
analysis.unassignedBySensor = count_by_sensor(reportSensor, ...
    validSensor & eligibleReport & reportAssignedTrack <= 0, sensorNumber);
analysis.reportsWithGateCandidateBySensor = count_by_sensor(reportSensor, ...
    validSensor & eligibleReport & reportCandidateCount > 0, sensorNumber);
analysis.gateCandidatePairBySensor = sum_by_sensor(reportSensor, ...
    reportCandidateCount, validSensor & eligibleReport, sensorNumber);
analysis.ambiguousReportBySensor = count_by_sensor(reportSensor, ...
    validSensor & eligibleReport & reportCandidateCount >= 2, sensorNumber);
analysis.maximumCandidateCountBySensor = max_by_sensor(reportSensor, ...
    reportCandidateCount, validSensor & eligibleReport, sensorNumber);
analysis.associationRatePct = safe_percent( ...
    analysis.assignedBySensor, analysis.eligibleInputBySensor);
analysis.gateCoveragePct = safe_percent( ...
    analysis.reportsWithGateCandidateBySensor, analysis.eligibleInputBySensor);
analysis.ambiguityRatePct = safe_percent( ...
    analysis.ambiguousReportBySensor, analysis.eligibleInputBySensor);
analysis.meanCandidateCountBySensor = safe_divide( ...
    analysis.gateCandidatePairBySensor, analysis.eligibleInputBySensor);
analysis.candidateCountBins = candidate_bins( ...
    reportSensor, reportCandidateCount, eligibleReport, sensorNumber);

[dominantTruthByTrack, trackPurity, mixedTrackCount] = ...
    dominant_track_truth(reportAssignedTrack, reportTruth);
analysis.trackTruthMap = dominantTruthByTrack;
validTruth = reportTruth > 0;
assignedTruth = validTruth & reportAssignedTrack > 0;
mappedTruth = map_track_truth(reportAssignedTrack, dominantTruthByTrack);
correctMask = assignedTruth & mappedTruth == reportTruth;
wrongMask = assignedTruth & mappedTruth > 0 & mappedTruth ~= reportTruth;
missMask = validTruth & eligibleReport & reportAssignedTrack <= 0;
policyFilteredTruthMask = validTruth & reportPolicyFiltered;
analysis.correctAssociationCount = sum(correctMask);
analysis.wrongAssociationCount = sum(wrongMask);
analysis.missAssociationCount = sum(missMask);
analysis.policyFilteredCount = sum(reportPolicyFiltered);
analysis.policyFilteredTruthCount = sum(policyFilteredTruthMask);
analysis.unscoredAssignedCount = sum(reportAssignedTrack > 0 & ~validTruth);
analysis.correctRateAssignedPct = safe_percent( ...
    analysis.correctAssociationCount, ...
    analysis.correctAssociationCount + analysis.wrongAssociationCount);
analysis.correctRateAllTruthPct = safe_percent( ...
    analysis.correctAssociationCount, ...
    analysis.correctAssociationCount + analysis.wrongAssociationCount + ...
    analysis.missAssociationCount);
analysis.correctBySensor = count_by_sensor(reportSensor, ...
    correctMask & validSensor, sensorNumber);
analysis.wrongBySensor = count_by_sensor(reportSensor, ...
    wrongMask & validSensor, sensorNumber);
analysis.missBySensor = count_by_sensor(reportSensor, ...
    missMask & validSensor, sensorNumber);
analysis.correctRateAssignedBySensorPct = safe_percent( ...
    analysis.correctBySensor, ...
    analysis.correctBySensor + analysis.wrongBySensor);
analysis.correctRateAllTruthBySensorPct = safe_percent( ...
    analysis.correctBySensor, analysis.correctBySensor + ...
    analysis.wrongBySensor + analysis.missBySensor);
analysis.mixedTrackCount = mixedTrackCount;
analysis.weightedTrackPurityPct = 100 * safe_mean(trackPurity);
[analysis.idSwitchCount, analysis.fragmentationCount] = ...
    identity_continuity(reportFrame, reportTruth, reportAssignedTrack);

validCostMargin = isfinite(reportBestCost) & isfinite(reportSecondBestCost);
analysis.meanBestSecondCostGap = safe_mean( ...
    reportSecondBestCost(validCostMargin) - reportBestCost(validCostMargin));
analysis.medianBestSecondCostGap = safe_median( ...
    reportSecondBestCost(validCostMargin) - reportBestCost(validCostMargin));
analysis.meanSelectedCost = safe_mean( ...
    reportSelectedCost(isfinite(reportSelectedCost)));
eligibleCandidateCount = reportCandidateCount(eligibleReport);
analysis.maximumCandidateCount = max_or_zero(eligibleCandidateCount);
analysis.meanCandidateCount = safe_mean(eligibleCandidateCount);
analysis.ambiguousReportCount = sum(eligibleCandidateCount >= 2);
analysis.ambiguousReportRatePct = safe_percent( ...
    analysis.ambiguousReportCount, numel(eligibleCandidateCount));

analysis.frameTime = frameTime;
analysis.frameInputCount = frameInput;
analysis.frameCandidatePairCount = frameCandidatePairCount;
analysis.frameMaximumCandidateCount = frameMaximumCandidateCount;
analysis.frameMdaClusterCount = frameMdaClusterCount;
analysis.frameMaximumMdaTrackCluster = frameMaximumMdaTrackCluster;
analysis.framePolicyFilteredCount = framePolicyFilteredCount;
analysis.frameCorrectCount = count_by_frame(reportFrame, correctMask, numel(history));
analysis.frameWrongCount = count_by_frame(reportFrame, wrongMask, numel(history));
analysis.frameMissCount = count_by_frame(reportFrame, missMask, numel(history));
analysis.detailFrames = sort_detail_frames(detailFrames);
analysis.detailFrameCount = numel(detailFrames);
analysis.hasData = ~isempty(reportSensor);
analysis.policyFilterDiagnosticAvailable = policyFilterDiagnosticAvailable;
end

function analysis = empty_analysis(sensorNames)
%EMPTY_ANALYSIS 创建字段齐全的空关联分析结构。
%   ANALYSIS = EMPTY_ANALYSIS(SENSORNAMES) 初始化固定传感器顺序下的
%   计数、比率和逐帧历史字段。计数单位为报告条数，比率单位为百分数；
%   尚无可计算样本的比率以NaN表示，避免将“无数据”误报为0%正确率。
sensorNumber = numel(sensorNames);
zero = zeros(1, sensorNumber);
analysis = struct( ...
    'hasData', false, ...
    'sensorNames', {sensorNames}, ...
    'inputBySensor', zero, ...
    'assignedBySensor', zero, ...
    'eligibleInputBySensor', zero, ...
    'policyFilteredBySensor', zero, ...
    'unassignedBySensor', zero, ...
    'reportsWithGateCandidateBySensor', zero, ...
    'gateCandidatePairBySensor', zero, ...
    'ambiguousReportBySensor', zero, ...
    'maximumCandidateCountBySensor', zero, ...
    'associationRatePct', nan(1, sensorNumber), ...
    'gateCoveragePct', nan(1, sensorNumber), ...
    'ambiguityRatePct', nan(1, sensorNumber), ...
    'meanCandidateCountBySensor', nan(1, sensorNumber), ...
    'candidateCountBins', zeros(sensorNumber, 4), ...
    'initiatedBySensor', zero, ...
    'directAssignedBySensor', zero, ...
    'gateRejectedBySensor', zero, ...
    'mdaRejectedBySensor', zero, ...
    'nearExistingSuppressedBySensor', zero, ...
    'localTrackSwitchPenaltyBySensor', zero, ...
    'localTrackHardRejectBySensor', zero, ...
    'localTrackOwnershipRejectBySensor', zero, ...
    'correctAssociationCount', 0, ...
    'wrongAssociationCount', 0, ...
    'missAssociationCount', 0, ...
    'policyFilteredCount', 0, ...
    'policyFilteredTruthCount', 0, ...
    'unscoredAssignedCount', 0, ...
    'correctRateAssignedPct', NaN, ...
    'correctRateAllTruthPct', NaN, ...
    'correctBySensor', zero, ...
    'wrongBySensor', zero, ...
    'missBySensor', zero, ...
    'correctRateAssignedBySensorPct', nan(1, sensorNumber), ...
    'correctRateAllTruthBySensorPct', nan(1, sensorNumber), ...
    'idSwitchCount', 0, ...
    'fragmentationCount', 0, ...
    'mixedTrackCount', 0, ...
    'weightedTrackPurityPct', NaN, ...
    'trackTruthMap', zeros(0, 2), ...
    'meanBestSecondCostGap', NaN, ...
    'medianBestSecondCostGap', NaN, ...
    'meanSelectedCost', NaN, ...
    'maximumCandidateCount', 0, ...
    'meanCandidateCount', NaN, ...
    'ambiguousReportCount', 0, ...
    'ambiguousReportRatePct', NaN, ...
    'frameTime', zeros(1, 0), ...
    'frameInputCount', zeros(1, 0), ...
    'frameCandidatePairCount', zeros(1, 0), ...
    'frameMaximumCandidateCount', zeros(1, 0), ...
    'frameMdaClusterCount', zeros(1, 0), ...
    'frameMaximumMdaTrackCluster', zeros(1, 0), ...
    'framePolicyFilteredCount', zeros(1, 0), ...
    'frameCorrectCount', zeros(1, 0), ...
    'frameWrongCount', zeros(1, 0), ...
    'frameMissCount', zeros(1, 0), ...
    'detailFrames', repmat(detail_frame_template(), 0, 1), ...
    'detailFrameCount', 0, ...
    'policyFilterDiagnosticAvailable', false);
end

function detail = detail_frame_template()
detail = struct('frameIndex', 0, 'timeSecond', NaN, ...
    'ambiguityScore', 0, 'mda', struct());
end

function frame = platform_frame(diagnostic)
frame = [];
if isstruct(diagnostic) && isfield(diagnostic, 'frameIndex') && ...
        isfield(diagnostic, 'assignedTrackId')
    frame = diagnostic;
    return;
end
if isstruct(diagnostic) && isfield(diagnostic, 'platform_association') && ...
        isstruct(diagnostic.platform_association)
    frame = diagnostic.platform_association;
end
end

function history = analysis_history(results)
history = cell(1, 0);
if ~isstruct(results)
    return;
end
if isfield(results, 'frameInfoHistory') && ...
        iscell(results.frameInfoHistory)
    history = results.frameInfoHistory;
elseif isfield(results, 'fusion_diagnostics_history') && ...
        iscell(results.fusion_diagnostics_history)
    history = results.fusion_diagnostics_history;
end
end

function value = struct_or(data, fieldName)
value = struct();
if isstruct(data) && isfield(data, fieldName) && ...
        isstruct(data.(fieldName))
    value = data.(fieldName);
end
end

function value = scalar_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        isnumeric(data.(fieldName)) && isscalar(data.(fieldName)) && ...
        isfinite(data.(fieldName))
    value = double(data.(fieldName));
end
end

function value = logical_or(data, fieldName, defaultValue)
value = defaultValue;
if isstruct(data) && isfield(data, fieldName) && ...
        isscalar(data.(fieldName))
    value = logical(data.(fieldName));
end
end

function value = row_or(data, fieldName)
value = zeros(1, 0);
if isstruct(data) && isfield(data, fieldName) && ...
        (isnumeric(data.(fieldName)) || islogical(data.(fieldName)))
    source = data.(fieldName);
    value = double(source(:))';
end
end

function value = pad_row(value, count, fillValue)
value = value(:)';
if numel(value) < count
    value(end + 1:count) = fillValue;
elseif numel(value) > count
    value = value(1:count);
end
end

function value = sensor_vector(data, fieldName, sensorNumber)
value = zeros(1, sensorNumber);
if ~isstruct(data) || ~isfield(data, fieldName) || ...
        ~isnumeric(data.(fieldName))
    return;
end
source = data.(fieldName)(:);
count = min(sensorNumber, numel(source));
value(1:count) = source(1:count);
end

function count = count_by_sensor(sensorId, mask, sensorNumber)
count = zeros(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    count(sensorIndex) = sum(mask & sensorId == sensorIndex);
end
end

function total = sum_by_sensor(sensorId, value, mask, sensorNumber)
total = zeros(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    index = mask & sensorId == sensorIndex;
    total(sensorIndex) = sum(value(index));
end
end

function maximum = max_by_sensor(sensorId, value, mask, sensorNumber)
maximum = zeros(1, sensorNumber);
for sensorIndex = 1:sensorNumber
    selected = value(mask & sensorId == sensorIndex);
    if ~isempty(selected)
        maximum(sensorIndex) = max(selected);
    end
end
end

function bins = candidate_bins(sensorId, candidateCount, eligibleMask, sensorNumber)
bins = zeros(sensorNumber, 4);
for sensorIndex = 1:sensorNumber
    selected = candidateCount(sensorId == sensorIndex & eligibleMask);
    bins(sensorIndex, 1) = sum(selected == 0);
    bins(sensorIndex, 2) = sum(selected == 1);
    bins(sensorIndex, 3) = sum(selected == 2);
    bins(sensorIndex, 4) = sum(selected >= 3);
end
end

function [map, purity, mixedTrackCount] = ...
        dominant_track_truth(assignedTrack, truthId)
map = zeros(0, 2);
purityNumerator = 0;
purityDenominator = 0;
mixedTrackCount = 0;
trackId = unique(assignedTrack(assignedTrack > 0 & truthId > 0));
for index = 1:numel(trackId)
    currentTruth = truthId(assignedTrack == trackId(index) & truthId > 0);
    truthValues = unique(currentTruth);
    count = zeros(size(truthValues));
    for truthIndex = 1:numel(truthValues)
        count(truthIndex) = sum(currentTruth == truthValues(truthIndex));
    end
    [bestCount, bestIndex] = max(count);
    map(end + 1, :) = [trackId(index), truthValues(bestIndex)]; %#ok<AGROW>
    purityNumerator = purityNumerator + bestCount;
    purityDenominator = purityDenominator + numel(currentTruth);
    mixedTrackCount = mixedTrackCount + (numel(truthValues) > 1);
end
purity = safe_divide(purityNumerator, purityDenominator);
end

function truth = map_track_truth(trackId, map)
truth = zeros(size(trackId));
for index = 1:size(map, 1)
    truth(trackId == map(index, 1)) = map(index, 2);
end
end

function [switchCount, fragmentationCount] = ...
        identity_continuity(frameIndex, truthId, assignedTrackId)
switchCount = 0;
fragmentationCount = 0;
truthValues = unique(truthId(truthId > 0));
for truthIndex = 1:numel(truthValues)
    selected = truthId == truthValues(truthIndex) & assignedTrackId > 0;
    if ~any(selected)
        continue;
    end
    frames = unique(frameIndex(selected));
    trackByFrame = zeros(1, numel(frames));
    for framePosition = 1:numel(frames)
        tracks = assignedTrackId(selected & frameIndex == frames(framePosition));
        trackByFrame(framePosition) = mode(tracks);
    end
    switchCount = switchCount + sum(diff(trackByFrame) ~= 0);
    fragmentationCount = fragmentationCount + ...
        max(0, numel(unique(trackByFrame)) - 1);
end
end

function count = count_by_frame(frameIndex, mask, frameNumber)
count = zeros(1, frameNumber);
for index = find(mask)
    frame = frameIndex(index);
    if frame >= 1 && frame <= frameNumber && frame == round(frame)
        count(frame) = count(frame) + 1;
    end
end
end

function detailFrames = sort_detail_frames(detailFrames)
if isempty(detailFrames)
    return;
end
[~, order] = sort([detailFrames.ambiguityScore], 'descend');
detailFrames = detailFrames(order);
end

function value = safe_percent(numerator, denominator)
value = 100 * safe_divide(numerator, denominator);
end

function value = safe_divide(numerator, denominator)
value = nan(size(numerator));
valid = denominator > 0;
value(valid) = numerator(valid) ./ denominator(valid);
end

function value = safe_mean(data)
data = data(isfinite(data));
if isempty(data)
    value = NaN;
else
    value = mean(data);
end
end

function value = safe_median(data)
data = data(isfinite(data));
if isempty(data)
    value = NaN;
else
    value = median(data);
end
end

function value = max_or_zero(data)
if isempty(data)
    value = 0;
else
    value = max(data);
end
end
