% Real-time test bench for evaluating the AFC plugin using a physical loudspeaker and microphone setup.
clear; close all;

% General parameters
fs = 16000; % Sample rate (Hz)
blockSize = 1024; % Block size (samples)
duration = 5; % Test duration (seconds)
audioInterface = 'Scarlett 2i2 USB'; % Name of the audio interface to use
externalExcitation = true; % Set to false to use generated source signal instead of external excitation

% AFC parameters
filterOrder = 4096; % Order of the adaptive filter
stepSize = 0.05; % Step size of the NLMS algorithm
bypass = false; % Set to true to bypass AFC

% Source signal parameters (only used if externalExcitation = false)
sourceType = 1; % Source signal type (1 = white noise, 2 = chirp, 3 = speech)
gain = 0.2; % Source signal gain factor


%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%

% Calculate the number of blocks to process
numBlocks = round(duration * fs / blockSize);
if numBlocks == 0
    error('Duration too short for block size and sample rate');
end

% Set up audio device reader and writer
deviceReader = audioDeviceReader(Device=audioInterface, ...
    NumChannels=1, ...
    SampleRate=fs, ...
    SamplesPerFrame=blockSize);
deviceWriter = audioDeviceWriter(Device=audioInterface, ...
    SampleRate=fs);

% Create and set up AFC plugin instance
afc = AFCPlugin;
setSampleRate(afc, fs);
afc.FilterOrder = filterOrder;
afc.StepSize = stepSize;

% Initialize buffers
microphoneSignal = zeros(numBlocks * blockSize, 1);
sourceSignal = zeros(numBlocks * blockSize, 1);
outputSignal = zeros(numBlocks * blockSize, 1);
residualSignal = zeros(numBlocks * blockSize, 1);
filterCoeffHistory = zeros(numBlocks, filterOrder);
attenuation = zeros(numBlocks, 1); % Attenuation in dB after AFC
% NOTE: True ERLE cannot be calculated without a feedback-only reference.
% The attenuation metric here serves as a proxy and is mostly meaningful when the input
% signal is dominated by feedback.
epsilon = 1e-12; % Small constant to avoid division by/with zero in attenuation calculation

if externalExcitation == false
    % Generate source signal
    switch sourceType
        case 1 % White noise
            sourceName = 'white_noise';
            rng(0); % Set random seed for reproducibility
            sourceSignal = gain * randn(numBlocks * blockSize, 1);
        case 2 % Chirp
            sourceName = 'chirp';
            f0 = 1; % Start frequency (Hz)
            f1 = fs/2; % End frequency (Hz)
            t = (0:numBlocks*blockSize-1) / fs; % Time vector
            k = (f1 - f0) / (t(end)); % Chirp rate (Hz/s)
            sourceSignal = gain * sin(2*pi*(f0*t + 0.5*k*t.^2))';
        case 3 % Speech
            sourceName = 'speech';
            filename = 'data/input/speech.mp3';
            [y, fs_audio] = audioread(filename);
            y = y(:,1); % Use only one channel
            if fs_audio ~= fs % Resample if needed
                y = resample(y, fs, fs_audio);
            end
            if length(y) < numBlocks*blockSize
                error('Speech file too short for specified duration');
            end
            sourceSignal = y(1:numBlocks*blockSize); % Copy N blocks to source signal buffer
            sourceSignal = gain * (sourceSignal / max(abs(sourceSignal))); % Normalize and apply gain
        otherwise
            error('Invalid source type');
    end
else
    sourceName = 'ext_excitation';
end

% Process blocks
out = zeros(blockSize, 1); % Preallocate output block
nOverruns = 0; % Overrun counter
nUnderruns = 0; % Underrun counter
disp(['Processing ', num2str(numBlocks), ' blocks of ', num2str(blockSize), ' samples (', num2str(numBlocks*blockSize), ' samples total)'])
for blockIdx = 1:numBlocks
    idxStart = (blockIdx-1) * blockSize + 1;
    idxEnd = blockIdx * blockSize;

    % Read microphone signal
    [micBlock,novr] = deviceReader();
    nOverruns = nOverruns + novr;

    if bypass == true
        % Skip AFC processing
        out = micBlock;
    else
        % Apply AFC to microphone signal
        out = process(afc, micBlock);
    end

    if externalExcitation == true
        % Save microphone signal
        microphoneSignal(idxStart:idxEnd) = micBlock;

        % Output the processed signal directly
        speakerBlock = out;
    else
        % Get next block of generated source signal
        sourceBlock = sourceSignal(idxStart:idxEnd);

        % Combine source and processed signal
        speakerBlock = sourceBlock + out;
    end

    % Write to speaker
    nUnderruns = nUnderruns + deviceWriter(speakerBlock);

    % Save processed signal
    outputSignal(idxStart:idxEnd) = out;

    % Calculate attenuation
    attenuation(blockIdx) = 10*log10((var(micBlock) + epsilon) / (var(out) + epsilon));

    % Log filter coefficients
    filterCoeffHistory(blockIdx,:) = afc.FilterCoefficients(1:afc.FilterOrder);
end
disp(['Overruns: ', num2str(nOverruns), ', Underruns: ', num2str(nUnderruns)]);

% Plot results
figure(1)
subplot(4,1,1)
if externalExcitation == true
    plot(microphoneSignal)
    xlabel('Sample')
    ylabel('Amplitude')
    xlim([0 numBlocks*blockSize])
    ylim([-1 1])
    yline(0);
    title('Microphone Signal (External Excitation)')
else
    plot(sourceSignal)
    xlabel('Sample')
    ylabel('Amplitude')
    xlim([0 numBlocks*blockSize])
    ylim([-1 1])
    yline(0);
    title('Source Signal')
end

subplot(4,1,2)
plot(outputSignal)
xlabel('Sample')
ylabel('Amplitude')
xlim([0 numBlocks*blockSize])
ylim([-1 1])
yline(0);
title('Output Signal')

subplot(4,1,3)
plot(attenuation, 'o-')
xlabel('Block')
ylabel('Attenuation (dB)')
xlim([1 numBlocks])
grid on
title('Attenuation After AFC')

subplot(4,1,4)
stem(filterCoeffHistory(end,:))
xlabel('Tap')
ylabel('Coefficient Value')
xlim([0 afc.FilterOrder])
ylim([-1 1])
title('Last Filter Coefficients')

figure(2)
imagesc(filterCoeffHistory');
colormap('jet');
colorbar;
xlabel('Sample Index');
ylabel('Coefficient Index');
title('Filter Coefficient History');


% Save results to a mat file
outDir = 'data/';

if bypass == true
    filename = [outDir, sourceName, '_afc_bypassed_realtime.mat'];
else
    filename = [outDir, sourceName, '_afc_realtime.mat'];
end

if externalExcitation == true
    save(filename, 'microphoneSignal', 'outputSignal', 'attenuation', 'filterCoeffHistory');
else
    save(filename, 'sourceSignal', 'outputSignal', 'attenuation', 'filterCoeffHistory');
end

% Release audio device reader and writer
release(deviceReader)
release(deviceWriter)