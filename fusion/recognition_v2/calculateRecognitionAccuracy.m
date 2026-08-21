function accuracy = calculateRecognitionAccuracy(recognitionResults, simTruth)
% calculateRecognitionAccuracy
% Compare recognition results with simTruth for four categorical attributes.

    attributes = {'type', 'friendfoe', 'military', 'interClass'};

    nResults = numel(recognitionResults);
    nTruth = numel(simTruth);
    nSamples = min(nResults, nTruth);

    if nSamples == 0
        accuracy = makeEmptyAccuracy(attributes);
        return;
    end

    accuracy = struct();
    accuracy.nResults = nResults;
    accuracy.nTruth = nTruth;
    accuracy.nSamples = nSamples;
    accuracy.attributes = attributes;

    for i = 1:numel(attributes)
        attr = attributes{i};
        correctMask = false(nSamples, 1);

        for k = 1:nSamples
            resultValue = getFieldOrDefault(recognitionResults(k), attr, []);
            truthValue = getFieldOrDefault(simTruth(k), attr, []);
            correctMask(k) = isequal(resultValue, truthValue);
        end

        correctCount = sum(correctMask);

        accuracy.(attr).correct = correctCount;
        accuracy.(attr).total = nSamples;
        accuracy.(attr).accuracy = correctCount / nSamples;
    end
end

function accuracy = makeEmptyAccuracy(attributes)
    accuracy = struct();
    accuracy.nResults = 0;
    accuracy.nTruth = 0;
    accuracy.nSamples = 0;
    accuracy.attributes = attributes;

    for i = 1:numel(attributes)
        attr = attributes{i};
        accuracy.(attr).correct = 0;
        accuracy.(attr).total = 0;
        accuracy.(attr).accuracy = NaN;
    end
end

function value = getFieldOrDefault(s, fieldName, defaultValue)
    if isstruct(s) && isfield(s, fieldName)
        value = s.(fieldName);
    else
        value = defaultValue;
    end
end
