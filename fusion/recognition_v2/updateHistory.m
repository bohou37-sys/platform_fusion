function historyData = updateHistory(historyData, sensorReports)
% updateHistory
% Append non-empty sensor reports into a bounded batch/sensor history.

    if isempty(sensorReports)
        return;
    end

    historyData.updateCounter = historyData.updateCounter + 1;
    updateId = historyData.updateCounter;

    for i = 1:numel(sensorReports)
        report = sensorReports(i);

        if ~isfield(report, 'batch') || isempty(report.batch)
            continue;
        end

        if isEmptySensorReport(report)
            continue;
        end

        report = removeUnknownValues(report);

        batchIdx = find([historyData.batches.batch] == report.batch, 1);

        if isempty(batchIdx)
            historyData.batches(end + 1, 1) = makeBatch(report.batch, updateId); %#ok<AGROW>
            batchIdx = numel(historyData.batches);
        end

        historyData.batches(batchIdx).lastUpdated = updateId;

        sensorName = getCharValue(report.name);
        sensorField = matlab.lang.makeValidName(sensorName);

        if ~isfield(historyData.batches(batchIdx).sensors, sensorField)
            historyData.batches(batchIdx).sensors.(sensorField) = makeSensorHistory(sensorName);
        end

        records = historyData.batches(batchIdx).sensors.(sensorField).records;
        records{end + 1} = report; %#ok<AGROW>

        if numel(records) > historyData.MaxHistory
            records = records(end - historyData.MaxHistory + 1:end);
        end

        historyData.batches(batchIdx).sensors.(sensorField).records = records;
    end

    while numel(historyData.batches) > historyData.MaxBatch
        [~, removeIdx] = min([historyData.batches.lastUpdated]);
        historyData.batches(removeIdx) = [];
    end
end

function tf = isEmptySensorReport(report)
    dataFields = {'track', 'rcs', 'type', 'friendfoe', 'military', 'interClass'};
    tf = true;

    for k = 1:numel(dataFields)
        fieldName = dataFields{k};
        if isfield(report, fieldName) && hasUsefulValue(report.(fieldName))
            tf = false;
            return;
        end
    end
end

function tf = hasUsefulValue(value)
    tf = ~isempty(value);

    if tf && isnumeric(value) && all(value == 0)
        tf = false;
    end
end

function report = removeUnknownValues(report)
    dataFields = {'rcs', 'type', 'friendfoe', 'military', 'interClass'};

    for k = 1:numel(dataFields)
        fieldName = dataFields{k};
        if isfield(report, fieldName) && isnumeric(report.(fieldName)) && ...
                all(report.(fieldName) == 0)
            report.(fieldName) = [];
        end
    end
end

function batch = makeBatch(batchId, updateId)
    batch = struct();
    batch.batch = batchId;
    batch.lastUpdated = updateId;
    batch.sensors = struct();
end

function sensorHistory = makeSensorHistory(sensorName)
    sensorHistory = struct();
    sensorHistory.name = sensorName;
    sensorHistory.records = {};
end
