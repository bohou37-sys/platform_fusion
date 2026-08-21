function [modelOutput, modelBPA] = inferFusionTrackTypeBPA(sensorData, typeLabels)
    modelOutput = struct('type', [], 'conf', []);
    modelBPA = [];

    idx = find(strcmp({sensorData.name}, 'FusionTrack'), 1);

    if isempty(idx) || isempty(sensorData(idx).track)
        return;
    end

    rcsSequence = getSensorRCS(sensorData, 'Radar');
    modelOutput = inferTypeFromFusionTrack(sensorData(idx).track, rcsSequence);

    if isempty(modelOutput.type) || isempty(modelOutput.conf)
        return;
    end

    modelBPA = buildCategoricalBPA(modelOutput.type, modelOutput.conf, typeLabels);
end

function rcs = getSensorRCS(sensorData, sensorName)
    rcs = [];

    if isempty(sensorData) || ~isfield(sensorData, 'name')
        return;
    end

    idx = find(strcmp({sensorData.name}, sensorName), 1);

    if isempty(idx) || ~isfield(sensorData(idx), 'rcs') || isempty(sensorData(idx).rcs)
        return;
    end

    rcs = sensorData(idx).rcs;
end
