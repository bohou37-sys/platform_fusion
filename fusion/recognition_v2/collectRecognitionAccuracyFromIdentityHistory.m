function [recognitionResults, recognitionTruth, recognitionAccuracy] = ...
    collectRecognitionAccuracyFromIdentityHistory(identityHistory)
% collectRecognitionAccuracyFromIdentityHistory
% Aggregate per-frame v2 recognition results and truth for accuracy stats.

    recognitionResults = [];
    recognitionTruth = [];

    if isempty(identityHistory)
        recognitionAccuracy = calculateRecognitionAccuracy(recognitionResults, recognitionTruth);
        return;
    end

    for k = 1:numel(identityHistory)
        identity = identityHistory{k};
        if isempty(identity)
            continue;
        end

        for i = 1:numel(identity)
            if isfield(identity(i), 'recognition_v2') && ~isempty(identity(i).recognition_v2) && ...
                    isfield(identity(i), 'recognitionTruth_v2') && ~isempty(identity(i).recognitionTruth_v2)
                recognitionResults = [recognitionResults, identity(i).recognition_v2]; %#ok<AGROW>
                recognitionTruth = [recognitionTruth, identity(i).recognitionTruth_v2]; %#ok<AGROW>
            end
        end
    end

    recognitionAccuracy = calculateRecognitionAccuracy(recognitionResults, recognitionTruth);
end
