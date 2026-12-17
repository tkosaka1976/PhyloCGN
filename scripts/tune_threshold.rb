require_relative 'avg_clade_algorithm'

# 使い方:
#   ruby tune_threshold.rb tree.nwk [--midpoint]

# --- 設定 ---
MIDPOINT   = !ARGV.delete("--midpoint").nil?   # 先に --midpoint を取り除く
INPUT_FILE = ARGV.shift

class ThresholdTuner
  def initialize(file_path)
    content = File.read(file_path).strip
    @root = AvgCladeAlgorithm.parse_newick(content)
    if MIDPOINT
      @root = AvgCladeAlgorithm.midpoint_root(@root)
      puts "Midpoint rooting done."
    end
    # ボトムアップでavg_pair_distを事前計算
    AvgCladeAlgorithm.calculate_avg_geometry(@root)
  end

  def analyze
    puts "=== 1. Data Statistics ==="

    all_lengths = @root.collect_lengths
    valid_lengths = all_lengths.select { |l| l > 0.0 }

    if valid_lengths.empty?
      puts "❌ Error: Branch lengths are all 0.0 or could not be parsed."
      return
    end

    max_len = valid_lengths.max
    avg_len = valid_lengths.sum / valid_lengths.size
    sorted = valid_lengths.sort
    median = sorted[sorted.size / 2]

    puts "✅ Successfully parsed branch lengths!"
    puts "   Max Length:        #{max_len.round(6)}"
    puts "   Avg Length:        #{avg_len.round(6)}"
    puts "   Median Length:     #{median.round(6)}"
    puts "   Total Nodes:       #{all_lengths.size}"
    puts "   Root avg_pair_dist: #{@root.avg_pair_dist.round(6)}"
    puts ""

    puts "=== 2. Threshold Simulation (Avg-Clade) ==="
    puts "閾値(Threshold)を変えた時のクラスタ数をシミュレーションします。"
    puts "判定基準: クレード内の平均ペアワイズ距離 <= Threshold"
    puts "目標のクラスタ数(例: 20〜50個)に近い行の Threshold を選んでください。"
    puts ""
    puts "Threshold | Clusters | Singletons | Avg Size"
    puts "-" * 45

    start_val = median > 0 ? median / 5.0 : 0.0001
    end_val = max_len

    steps = []
    curr = start_val
    while curr <= end_val
      steps << curr
      curr *= 1.8
    end
    steps += [0.01, 0.05, 0.1, 0.5, 1.0, 2.0, 5.0, 10.0]
    steps = steps.uniq.sort.select { |v| v > 0 }

    steps.each do |th|
      clusters = simulate_avg_clade(@root, th)
      count = clusters.size
      singletons = clusters.count { |c| c[:count] == 1 }
      avg_size = count > 0 ? (clusters.map { |c| c[:count] }.sum.to_f / count) : 0

      printf "%9.5f | %8d | %10d | %8.1f\n", th, count, singletons, avg_size
    end
    puts "-" * 45
  end

  private

  # --- avg_cladeシミュレーション (Top-Down) ---
  # avg_pair_dist <= threshold のクレードをクラスタとする
  # (本体の decompose_tree と同じ判定)
  def simulate_avg_clade(node, threshold)
    if node.avg_pair_dist <= threshold
      [{ node: node, count: node.num_leaves }]
    elsif node.is_leaf?
      [{ node: node, count: 1 }]
    else
      node.children.flat_map { |c| simulate_avg_clade(c, threshold) }
    end
  end
end

# --- 実行 ---
puts "Checking #{INPUT_FILE} ..."
tuner = ThresholdTuner.new(INPUT_FILE)
tuner.analyze
