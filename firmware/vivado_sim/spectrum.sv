// Spectrum of collected samples, calculated inside the simulation, so that the Vivado waveform window can show it.
// put() collects 2**M samples, run(tones) calculates, play() draws the spectrum along the time axis: `span` ns for the whole range.
`timescale 1ns / 1ps
module spectrum #(parameter int M = 14) ();
    localparam int  N = 1 << M, W = 9;                          // W: half width of a tone in bins with the 7-term Blackman-Harris window
    localparam real PI = 3.14159265358979323846;
    localparam real A [0:6] = '{0.27105140069342, 0.43329793923448, 0.21812299954311, 0.06592544638803, 0.01081174209837, 0.00077658482522, 0.00001388721735};
    real re [0:N-1], im [0:N-1], p [0:N-1];
    bit  own [0:N-1];
    int  n = 0;
    int  sfdr_x10 = 0, snr_x10 = 0;                             // dB times 10: weakest tone to highest spur, all tones to everything else
    logic signed [15:0] dBc_x100 = -12000;                      // relative to the strongest tone, in 0.01 dB
    real top;

    function void put(input real a, input real b); if (n < N) begin re[n] = a;  im[n] = b;  n = n + 1; end endfunction

    task run(input int tones, input bit cplx);
        automatic int  half, j, k, e, len = cplx ? N : N / 2;
        automatic real c, s, tr, ti, w, spur = 0, lowest = 1.0e300, sig = 0, rest = 0;
        for (int i = 0; i < N; i++) begin
            w = 0;  for (int t = 0; t < 7; t++) w += (t % 2 ? -A[t] : A[t]) * $cos(2.0 * PI * t * i / N);
            re[i] *= w;  im[i] *= w;  p[i] = 0;  own[i] = 0;
        end
        for (int i = 0; i < N; i++) begin                       // bit reversal, then a radix-2 FFT
            j = 0;  for (int b = 0; b < M; b++) if (i[b]) j |= 1 << (M - 1 - b);
            if (j > i) begin tr = re[i];  re[i] = re[j];  re[j] = tr;  ti = im[i];  im[i] = im[j];  im[j] = ti; end
        end
        for (half = 1; half < N; half *= 2)
            for (k = 0; k < half; k++) begin
                c = $cos(PI * k / half);  s = -$sin(PI * k / half);
                for (int i = k; i < N; i += 2 * half) begin
                    j = i + half;  tr = re[j] * c - im[j] * s;  ti = re[j] * s + im[j] * c;
                    re[j] = re[i] - tr;  im[j] = im[i] - ti;  re[i] += tr;  im[i] += ti;
                end
            end
        top = 0;  for (int i = 0; i < len; i++) begin p[i] = re[i] * re[i] + im[i] * im[i];  if (p[i] > top) top = p[i]; end
        for (int i = -W; i <= W; i++) if (!cplx && i >= 0) own[i] = 1;                        // real signals: the bins at DC are left out, complex ones: DC is a spur
        for (int t = 0; t < tones; t++) begin
            e = -1;  for (int i = 0; i < len; i++) if (!own[i] && (e < 0 || p[i] > p[e])) e = i;
            if (p[e] < lowest) lowest = p[e];
            for (int i = e - W; i <= e + W; i++) if (cplx || (i >= 0 && i < len)) begin if (!own[(i + N) % N]) sig += p[(i + N) % N];  own[(i + N) % N] = 1; end
        end
        for (int i = 0; i < len; i++) if (!own[i]) begin rest += p[i];  if (p[i] > spur) spur = p[i]; end
        sfdr_x10 = $rtoi(100.0 * $log10(lowest / spur) + 0.5);  snr_x10 = $rtoi(100.0 * $log10(sig / rest) + 0.5);  n = 0;
    endtask

    // points: number of steps, each shows the highest bin inside it. mirror: draw from the upper end (second Nyquist zone)
    // bit 0 toggles with every step: the window joins the points of a signal where it changes, so it must change at every point
    task play(input int points, input real span, input bit cplx, input bit mirror);
        automatic int len = cplx ? N : N / 2, g = len / points, i, v;  automatic real m;
        for (int q = 0; q < points; q++) begin
            m = 0;
            for (int b = 0; b < g; b++) begin
                i = mirror ? len - 1 - (q * g + b) : q * g + b;  if (cplx) i = (i + N / 2) % N;
                if (p[i] > m) m = p[i];
            end
            m = m > 0 ? 10.0 * $log10(m / top) : -120.0;  v = m < -120.0 ? -12000 : $rtoi(100.0 * m);  dBc_x100 = {v[15:1], q[0]};
            #(span / points);
        end
        dBc_x100 = -12000;
    endtask
endmodule
