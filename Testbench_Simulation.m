% Simulation test bench for evaluating the AFC plugin using a virtual feedback path.
clear; close all;

% General parameters
fs = 16000; % Sample rate (Hz)
blockSize = 1024; % Block size (samples)
duration = 5; % Test duration (seconds)

% AFC parameters
filterOrder = 4096; % Order of the adaptive filter
stepSize = 0.05; % Step size of the NLMS algorithm
bypass = false; % Set to true to bypass AFC

% Source signal parameters
sourceType = 1; % Source signal type (1 = white noise, 2 = chirp, 3 = speech)
gain = 0.2; % Source signal gain factor

% Feedback parameters
feedbackGain = 0.5; % Feedback gain factor
feedbackDelay = 50; % Feedback delay (samples)


%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%

% Calculate the number of blocks to process
numBlocks = round(duration * fs / blockSize);
if numBlocks == 0
    error('Duration too short for block size and sample rate');
end

% Create and set up AFC plugin instance
afc = AFCPlugin;
setSampleRate(afc, fs);
afc.FilterOrder = filterOrder;
afc.StepSize = stepSize;

% Initialize buffers
sourceSignal = zeros(numBlocks * blockSize, 1);
outputSignal = zeros(numBlocks * blockSize, 1);
feedbackSignal = zeros((numBlocks * blockSize) + feedbackDelay, 1);
residualSignal = zeros(numBlocks * blockSize, 1);
filterCoeffHistory = zeros(numBlocks, filterOrder);
ERLE = zeros(numBlocks, 1); % Echo Return Loss Enhancement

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
      sourceName = 'speech'
      filename = 'data/input/speech.mp3';
      [y, fs_audio] = audioread(filename);
      y = y(:,1); % Use only one channel
      if fs_audio ~= fs % Resample if needed
         y = resample(y, fs, fs_audio);
      end
      if length(y) < numBlocks*blockSize
         error('Speech file too short for specified duration');
      end
      sourceSignal = y(1:numBlocks*blockSize); % Copy numBlocks blocks to source signal buffer
      sourceSignal = gain * (sourceSignal / max(abs(sourceSignal))); % Normalize and apply gain
   otherwise
      error('Invalid source type');
end

% Process blocks
out = zeros(blockSize, 1); % Preallocate output block
disp(['Processing ', num2str(numBlocks), ' blocks of ', num2str(blockSize), ' samples (', num2str(numBlocks*blockSize), ' samples total)'])
for blockIdx = 1:numBlocks
   idxStart = (blockIdx-1) * blockSize + 1;
   idxEnd = blockIdx * blockSize;

   % Get next block of source signal
   sourceBlock = sourceSignal(idxStart:idxEnd);

   % Add last output block to feedback buffer (simulated acoustic path)
   feedbackSignal(idxStart+feedbackDelay:idxEnd+feedbackDelay) = out * feedbackGain;

   % Get next feedback block
   feedbackBlock = feedbackSignal(idxStart:idxEnd);

   % Combine source and feedback to simulate microphone signal
   micBlock = sourceBlock + feedbackBlock;

    if bypass == true
        % Skip AFC processing
        out = micBlock;
    else
        % Apply AFC to microphone signal
        out = process(afc, micBlock);
    end

   % Save processed signal
   outputSignal(idxStart:idxEnd) = out;

   % Calculate residual
   residualBlock = out - sourceBlock;
   residualSignal(idxStart:idxEnd) = residualBlock;

   % Calculate ERLE
   ERLE(blockIdx) = 10*log10(var(feedbackBlock) / var(residualBlock));

   % Log filter coefficients
   filterCoeffHistory(blockIdx,:) = afc.FilterCoefficients(1:afc.FilterOrder);
end

% Plot results
figure(1)
subplot(5,1,1)
plot(sourceSignal)
xlabel('Sample')
ylabel('Amplitude')
xlim([0 numBlocks*blockSize])
ylim([-1 1])
yline(0);
title('Source Signal')

subplot(5,1,2)
plot(outputSignal)
xlabel('Sample')
ylabel('Amplitude')
xlim([0 numBlocks*blockSize])
ylim([-1 1])
yline(0);
title('Output Signal')

subplot(5,1,3)
plot(residualSignal)
xlabel('Sample')
ylabel('Amplitude')
xlim([0 numBlocks*blockSize])
ylim([-1 1])
yline(0);
title('Residual Signal')

subplot(5,1,4)
plot(ERLE, 'o-')
xlabel('Block')
ylabel('ERLE (dB)')
xlim([1 numBlocks])
ylim([-10 40])
grid on
title('Echo Return Loss Enhancement (ERLE)')

subplot(5,1,5)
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
    filename = [outDir, sourceName, '_afc_bypassed_simulation.mat'];
else
    filename = [outDir, sourceName, '_afc_simulation.mat'];
end

save(filename, 'sourceSignal', 'outputSignal', 'residualSignal', 'ERLE', 'filterCoeffHistory');
