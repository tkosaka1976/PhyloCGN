require 'json'
require 'csv'
require 'optparse'
require_relative 'avg_clade_algorithm'

# ==========================================
# 設定
# ==========================================
# 使い方:
#   ruby treeclustering2json_csv.rb --input tree.nwk --output out --threshold 0.045 [--midpoint]

params = ARGV.getopts("", "threshold:0.5", "input:", "output:", "midpoint")

THRESHOLD   = params["threshold"].to_f
INPUT_FILE  = params["input"]
MIDPOINT    = params["midpoint"]
OUTPUT_CSV  = "#{params["output"]}_cut.csv"
OUTPUT_JSON = "#{params["output"]}_cut.json"

# ==========================================
# クラスタリング
# ==========================================

class AvgCladeTreeClusterer
  def initialize(file_path)
    content = File.read(file_path).strip
    puts "Parsing Newick file..."
    @root = AvgCladeAlgorithm.parse_newick(content)
    if MIDPOINT
      @root = AvgCladeAlgorithm.midpoint_root(@root)
      puts "Midpoint rooting done."
    end
    puts " -> Total leaves: #{@root.get_leaves.size}"

    @cluster_stats = {}

    puts "Calculating avg_clade geometry (bottom-up)..."
    AvgCladeAlgorithm.calculate_avg_geometry(@root)
    puts " -> Root avg_pair_dist: #{@root.avg_pair_dist.round(6)}"
  end

  def run(threshold)
    puts "Clustering with Threshold = #{threshold} (Avg-Clade Method)..."
    @cluster_counter = 0
    @threshold = threshold
    @cluster_stats = {}

    decompose_tree(@root)      # トップダウンで判定
    assign_singletons(@root)   # 漏れ防止

    puts " -> Generated #{@cluster_counter} clusters."
  end

  def save_outputs
    color_map = generate_colors(@cluster_counter)
    leaves = @root.get_leaves

    CSV.open(OUTPUT_CSV, "w") do |csv|
      csv << %w[Sequence_ID Clade_ID Color_Hex Clade_AvgPairDist]
      leaves.each do |leaf|
        cid = leaf.cluster_id
        color = color_map[cid] || "#000000"
        avg_val = @cluster_stats[cid] ? @cluster_stats[cid][:avg_pair_dist] : 0.0
        name_str = (leaf.name.nil? || leaf.name.strip.empty?) ? "Unnamed" : leaf.name
        csv << [name_str, cid, color, avg_val.round(6)]
      end
    end
    puts "✅ Saved CSV: #{OUTPUT_CSV}"

    File.open(OUTPUT_JSON, "w") { |f| f.write(JSON.pretty_generate(@root.to_h, max_nesting: false)) }
    puts "✅ Saved JSON: #{OUTPUT_JSON}"
  end

  private

  # --- 分割ロジック (Top-Down) ---
  def decompose_tree(node)
    return if node.cluster_id

    if node.avg_pair_dist <= @threshold
      @cluster_counter += 1
      @cluster_stats[@cluster_counter] = { avg_pair_dist: node.avg_pair_dist }
      fill_cluster_id(node, @cluster_counter)
    elsif node.is_leaf?
      # 葉なのに閾値超え(通常ありえないがガード)
      @cluster_counter += 1
      @cluster_stats[@cluster_counter] = { avg_pair_dist: 0.0 }
      node.cluster_id = @cluster_counter
    else
      node.children.each { |c| decompose_tree(c) }
    end
  end

  def fill_cluster_id(node, id)
    node.cluster_id = id
    node.children.each { |c| fill_cluster_id(c, id) }
  end

  def assign_singletons(node)
    if node.is_leaf? && node.cluster_id.nil?
      @cluster_counter += 1
      @cluster_stats[@cluster_counter] = { avg_pair_dist: 0.0 }
      node.cluster_id = @cluster_counter
    end
    node.children.each { |c| assign_singletons(c) }
  end

  # --- 色生成 ---
  def generate_colors(n)
    map = {}
    (1..n).each do |i|
      hue = ((i * 137.5) % 360).round
      map[i] = hsl_to_hex(hue, 0.75, 0.45)
    end
    map
  end

  def hsl_to_hex(h, s, l)
    c = (1 - (2 * l - 1).abs) * s
    x = c * (1 - ((h / 60.0) % 2 - 1).abs)
    m = l - c / 2.0
    r, g, b = 0, 0, 0
    if    h < 60  then r, g, b = c, x, 0
    elsif h < 120 then r, g, b = x, c, 0
    elsif h < 180 then r, g, b = 0, c, x
    elsif h < 240 then r, g, b = 0, x, c
    elsif h < 300 then r, g, b = x, 0, c
    else               r, g, b = c, 0, x
    end
    hex = ->(v) { "%02x" % ((v + m) * 255).round }
    "##{hex[r]}#{hex[g]}#{hex[b]}"
  end
end

# ==========================================
# 実行
# ==========================================
puts "--- Start Avg-Clade TreeCluster Logic ---"
clusterer = AvgCladeTreeClusterer.new(INPUT_FILE)
clusterer.run(THRESHOLD)
clusterer.save_outputs
puts "--- Done ---"
