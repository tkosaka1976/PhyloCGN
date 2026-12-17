# avg_clade 法の共通部分
#   - Node クラス
#   - Newick パーサ
#   - avg_clade 幾何計算(ボトムアップ)
#   - midpoint rooting
module AvgCladeAlgorithm
  class Node
    attr_accessor :name, :length, :children
    # 解析用プロパティ
    attr_accessor :cluster_id   # 割り当てられたクラスタID
    attr_accessor :color        # 色
    # avg_clade 用プロパティ
    attr_accessor :num_leaves        # このノード以下の葉の数
    attr_accessor :total_leaf_dist   # 各葉からこのノードまでの距離合計
    attr_accessor :total_pair_dist   # クレード内の全ペアワイズ距離合計
    attr_accessor :avg_pair_dist     # 平均ペアワイズ距離

    def initialize
      @name = ""
      @length = 0.0
      @children = []
      @cluster_id = nil
      @num_leaves = 0
      @total_leaf_dist = 0.0
      @total_pair_dist = 0.0
      @avg_pair_dist = 0.0
    end

    def is_leaf?
      @children.empty?
    end

    def get_leaves
      return [self] if is_leaf?
      @children.flat_map(&:get_leaves)
    end

    def collect_lengths
      my_len = [@length]
      @children.each { |c| my_len += c.collect_lengths }
      my_len
    end

    def to_h
      {
        name: @name,
        length: @length,
        cluster: @cluster_id,
        avg_pair_dist: @avg_pair_dist.round(6),
        children: @children.map(&:to_h)
      }
    end
  end

  module_function

  # --- Newick Parser ---
  def parse_newick(str)
    str = str.strip.gsub(/[\r\n]/, '')
    tokens = str.gsub(/([(),:;])/, ' \1 ').split(/\s+/).reject(&:empty?)

    root = Node.new
    current = root
    ancestors = []
    state = :start

    tokens.each do |token|
      case token
      when '('
        n = Node.new
        current.children << n
        ancestors.push(current)
        current = n
        state = :start
      when ','
        current = ancestors.last
        n = Node.new
        current.children << n
        current = n
        state = :start
      when ')'
        current = ancestors.pop
        state = :post_node
      when ':'
        state = :length
      when ';'
        break
      else
        if state == :length
          current.length = Float(token) rescue 0.0
          state = :start
        else
          current.name = token
        end
      end
    end

    if root.children.size == 1
      real_root = root.children[0]
      real_root.length += root.length
      return real_root
    end
    root
  end

  # --- avg_clade 幾何計算 (Bottom-Up) ---
  # TreeCluster.py の min_clusters_threshold_avg_clade と同じ考え方
  def calculate_avg_geometry(node)
    if node.is_leaf?
      node.num_leaves      = 1
      node.total_leaf_dist = 0.0
      node.total_pair_dist = 0.0
      node.avg_pair_dist   = 0.0
      return
    end

    node.children.each { |c| calculate_avg_geometry(c) }

    node.num_leaves = node.children.sum(&:num_leaves)

    # 各子のtotal_leaf_distをこのノード基準に換算
    total_leaf_dist_thru = node.children.map do |c|
      c.total_leaf_dist + (c.num_leaves * c.length)
    end
    node.total_leaf_dist = total_leaf_dist_thru.sum

    # ペアワイズ距離合計 = 各子クレード内 + クレードをまたぐペア
    within = node.children.sum(&:total_pair_dist)

    across = 0.0
    node.children.each_with_index do |ci, i|
      node.children.each_with_index do |cj, j|
        next if j <= i
        across += total_leaf_dist_thru[i] * cj.num_leaves
        across += total_leaf_dist_thru[j] * ci.num_leaves
      end
    end

    node.total_pair_dist = within + across

    n = node.num_leaves
    pair_count = (n * (n - 1)) / 2.0
    node.avg_pair_dist = pair_count > 0 ? node.total_pair_dist / pair_count : 0.0
  end

  # --- Midpoint rooting ---
  # 最長の葉間パス(直径)の中点に新しい根を置いて木を組み直す
  def midpoint_root(root)
    # (1) 無向グラフ(隣接リスト)にする
    adj = Hash.new { |h, k| h[k] = [] }
    stack = [root]
    until stack.empty?
      n = stack.pop
      n.children.each do |c|
        adj[n] << [c, c.length]
        adj[c] << [n, c.length]
        stack.push(c)
      end
    end

    # 根が2分岐なら次数2の節点なので除去して子同士を直結
    if root.children.size == 2
      a, b = root.children
      adj[a].reject! { |x, _| x.equal?(root) }
      adj[b].reject! { |x, _| x.equal?(root) }
      w = a.length + b.length
      adj[a] << [b, w]
      adj[b] << [a, w]
      adj.delete(root)
    end

    # (2) 始点からの距離と親を求める(非再帰)
    walk = lambda do |start|
      dist = { start => 0.0 }
      parent = { start => nil }
      st = [start]
      until st.empty?
        u = st.pop
        adj[u].each do |v, w|
          next if dist.key?(v)
          dist[v] = dist[u] + w
          parent[v] = u
          st.push(v)
        end
      end
      [dist, parent]
    end

    # (3) 直径の両端 A, B
    leaves = adj.keys.select { |n| adj[n].size == 1 }
    return root if leaves.size < 2

    dist0, _ = walk.call(leaves.first)
    a = leaves.max_by { |n| dist0[n] }
    dist_a, par_a = walk.call(a)
    b = leaves.max_by { |n| dist_a[n] }
    diameter = dist_a[b]
    half = diameter / 2.0
    puts " -> Tree diameter: #{diameter.round(6)} (#{a.name} - #{b.name})"

    # (4) B から A へ戻り、A から half の位置にある枝 (p_node - cur) を探す
    cur = b
    cur = par_a[cur] while par_a[cur] && dist_a[par_a[cur]] > half
    p_node = par_a[cur]
    return root if p_node.nil?

    edge_len = dist_a[cur] - dist_a[p_node]
    t = half - dist_a[p_node]   # p_node 側から新しい根までの距離

    # (5) その枝の途中に新しい根を挿入
    adj[p_node].reject! { |x, _| x.equal?(cur) }
    adj[cur].reject!    { |x, _| x.equal?(p_node) }
    r = Node.new
    adj[r] = [[p_node, t], [cur, edge_len - t]]
    adj[p_node] << [r, t]
    adj[cur]    << [r, edge_len - t]

    # (6) r を根にして Node の木を組み直す(元の Node は壊さない)
    copy = { r => Node.new }
    visited = { r => true }
    st = [r]
    until st.empty?
      u = st.pop
      adj[u].each do |v, w|
        next if visited[v]
        visited[v] = true
        nv = Node.new
        nv.name   = v.name
        nv.length = w
        copy[u].children << nv
        copy[v] = nv
        st.push(v)
      end
    end
    copy[r]
  end
end
