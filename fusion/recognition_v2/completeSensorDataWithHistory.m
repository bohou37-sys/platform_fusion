function completedSensorData = completeSensorDataWithHistory(historyData, currentSensorData)
% completeSensorDataWithHistory
% Complete current sensor reports with bounded history before fusion.
%
% Rules:
%   1. track and rcs collect all history values plus current values.
%   2. type/friendfoe/military/interClass use current known values first.
%      If current values are empty or 0, use history voting results.

    completedSensorData = currentSensorData;

    for i = 1:numel(completedSensorData)
        report = completedSensorData(i);

        if ~isfield(report, 'batch') || isempty(report.batch) || ...
                ~isfield(report, 'name') || isempty(report.name)
            continue;
        end

        records = getHistoryRecords(historyData, report.batch, report.name);

        completedSensorData(i).track = collectTrackHistory(records, completedSensorData(i).track);
        completedSensorData(i).rcs = collectRCSVector(records, completedSensorData(i).rcs);

        completedSensorData(i).type = voteWithCurrent(records, 'type', completedSensorData(i).type);
        completedSensorData(i).friendfoe = voteWithCurrent(records, 'friendfoe', completedSensorData(i).friendfoe);
        completedSensorData(i).military = voteWithCurrent(records, 'military', completedSensorData(i).military);
        completedSensorData(i).interClass = voteWithCurrent(records, 'interClass', completedSensorData(i).interClass);
    end
end

function trackHistory = collectTrackHistory(records, currentTrack)
    trackHistory = struct();
    hasData = false;

    for k = 1:numel(records)
        record = records{k};
        if isfield(record, 'track') && ~isempty(record.track)
            [trackHistory, hasData] = appendTrack(trackHistory, record.track, hasData);
        end
    end

    if ~isempty(currentTrack)
        [trackHistory, hasData] = appendTrack(trackHistory, currentTrack, hasData);
    end

    if ~hasData
        trackHistory = [];
    end
end

function [trackHistory, hasData] = appendTrack(trackHistory, track, hasData)
    fields = fieldnames(track);

    for i = 1:numel(fields)
        fieldName = fields{i};
        value = track.(fieldName);

        if isempty(value)
            continue;
        end

        if ~isfield(trackHistory, fieldName)
            trackHistory.(fieldName) = [];
        end

        trackHistory.(fieldName) = [trackHistory.(fieldName), value(:)']; %#ok<AGROW>
        hasData = true;
    end
end

function values = collectRCSVector(records, currentValue)
    values = [];

    for k = 1:numel(records)
        record = records{k};
        if isfield(record, 'rcs') && isKnownValue(record.rcs)
            values = [values, record.rcs(:)']; %#ok<AGROW>
        end
    end

    if isKnownValue(currentValue)
        values = [values, currentValue(:)'];
    end
end

function records = getHistoryRecords(historyData, batchId, sensorName)
    records = {};

    if isempty(historyData.batches)
        return;
    end

    batchIdx = find([historyData.batches.batch] == batchId, 1);

    if isempty(batchIdx)
        return;
    end

    sensorField = matlab.lang.makeValidName(getCharValue(sensorName));

    if ~isfield(historyData.batches(batchIdx).sensors, sensorField)
        return;
    end

    records = historyData.batches(batchIdx).sensors.(sensorField).records;
end

function value = voteWithCurrent(records, fieldName, currentValue)
    if isKnownValue(currentValue)
        value = currentValue;
        return;
    end

    historyValues = [];

    for k = 1:numel(records)
        record = records{k};
        if isfield(record, fieldName) && isKnownValue(record.(fieldName))
            historyValues(end + 1) = record.(fieldName); %#ok<AGROW>
        end
    end

    value = majorityVote(historyValues);
end

function tf = isKnownValue(value)
    tf = ~isempty(value);

    if tf && isnumeric(value) && all(value == 0)
        tf = false;
    end
end

function value = majorityVote(values)
    if isempty(values)
        value = [];
        return;
    end

    labels = unique(values, 'stable');
    counts = zeros(size(labels));

    for i = 1:numel(labels)
        counts(i) = sum(values == labels(i));
    end

    [~, idx] = max(counts);
    value = labels(idx);
end
