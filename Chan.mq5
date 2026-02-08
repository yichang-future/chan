//+------------------------------------------------------------------+
//|                                                         Chan.mq5 |
//|                                           Copyright 2026, Gavin. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, Gavin."
#property link      "https://www.mql5.com"
#property version   "1.00"
#property indicator_chart_window

//--- 枚举定义 ---
enum ENUM_CENTRAL_TYPE {
   LEVEL_STROKE,  // 笔中枢
   LEVEL_SEGMENT  // 线段中枢
};

struct CustomBar {
   datetime time;
   double   high;
   double   low;
   int      direction;
   int      original_index; // 记录原始 K 线的索引
};

enum ENUM_FRACTAL_TYPE { FRACTAL_NONE, FRACTAL_TOP, FRACTAL_BOTTOM };

struct FractalPoint {
   ENUM_FRACTAL_TYPE type;
   double   price;
   datetime time;
   int      bar_index; // 在 cleanedBars 中的索引
   int      orig_index; // 在原始图表上的索引
};

// 存储笔端点的结构体
struct StrokePoint {
   ENUM_FRACTAL_TYPE type;
   double price;
   datetime time;
};

struct FeatureElement {
   double high;
   double low;
   datetime time;
   int direction;    // 1上, -1下
   int top_idx;      // 这一笔的高点在 allStrokes 中的索引
   int bottom_idx;   // 这一笔的低点在 allStrokes 中的索引
   int stroke_index; // 记录对应 allStrokes 的索引
};

struct SegmentPoint {
   double price;
   datetime time;
   int stroke_index; // 记录是哪一笔的终点
};

// 修改结构体以兼容两种模式
struct CentralPoint {
   double   high;    // 中枢上沿 (ZG)
   double   low;     // 中枢下沿 (ZD)
   datetime start;   // 中枢开始时间
   datetime end;     // 中枢结束时间
};

//--- 输入参数 ---
input bool     InpShowFractal  = false;          // 是否显示：分型
input bool     InpShowStroke   = true;          // 是否显示：笔 (Stroke)
input bool     InpShowSegment  = true;          // 是否显示：线段 (Segment)
input bool     InpShowCentral  = true;          // 是否显示：中枢 (Central)
input color    InpStrokeColor  = clrDodgerBlue; // 笔的颜色
input color    InpSegmentColor = clrRed;        // 线段颜色
input color    InpCentralColor = clrGoldenrod;  // 中枢颜色
input int      InpMaxBars = 5000;               // 仅计算最近多少根K线，防止历史数据过多导致卡顿
input ENUM_CENTRAL_TYPE InpCentralLevel = LEVEL_STROKE; // 中枢计算层级

//--- 全局变量
CustomBar    cleanedBars[];      // 记录处理合并后的K线
FractalPoint allFractals[];      // 记录所有K线分型数据
StrokePoint  allStrokes[];       // 记录最终生成的笔
SegmentPoint allSegments[];      // 记录最终生成的线段
CentralPoint allCentrals[];      // 存储识别出的中枢

datetime     lastBarTime = 0;    // 记录最后一根K线时间，防止重复重绘

//+------------------------------------------------------------------+
//| Custom indicator initialization function                         |
//+------------------------------------------------------------------+
int OnInit() {
//--- indicator buffers mapping

//---
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| 删除指标时                                                         |
//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
// 删除所有以 "Chan" 开头的对象
   ObjectsDeleteAll(0, "Chan");

// 强制刷新图表以确保视觉上立即消失
   ChartRedraw(0);
}
//+------------------------------------------------------------------+
//| Custom indicator iteration function                              |
//+------------------------------------------------------------------+
int OnCalculate(const int32_t rates_total,
                const int32_t prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int32_t &spread[]) {
//---

//--- return value of prev_calculated for next call
// 1. 处理包含关系
   int limit = rates_total - prev_calculated;
   if(limit <= 0 && time[rates_total-1] == lastBarTime) return(rates_total);

   lastBarTime = time[rates_total-1];

// 优化 2: 限制计算深度。只取最近 InpMaxBars 根原始 K 线进行包含处理
   int start_pos = MathMax(0, rates_total - InpMaxBars);
   int count = rates_total - start_pos;

   ProcessInclusion(time, high, low, start_pos, rates_total);

   IdentifyFractals();        // 识别分型
   IdentifyStrokes();         // 识别笔

// 3. 绘图验证
   if(InpShowFractal) PlotFractals();
   else ObjectsDeleteAll(0, "ChanFrac_");

   if(InpShowStroke) PlotStrokes();
   else ObjectsDeleteAll(0, "ChanStroke_");

   if(InpShowSegment) {
      IdentifySegments();     // 线段识别,不显示线段时不识别
      PlotSegments();         // 根据参数显示线段
   } else ObjectsDeleteAll(0, "ChanSegment_");


   if(InpShowCentral && ((InpShowSegment && InpCentralLevel == LEVEL_SEGMENT) || InpCentralLevel == LEVEL_STROKE)) {
      IdentifyCentrals();
      PlotCentrals();
   } else ObjectsDeleteAll(0, "ChanCentral_");

   return(rates_total);
}

//+------------------------------------------------------------------+
//| Timer function                                                   |
//+------------------------------------------------------------------+
void OnTimer() {
//---

}
//+------------------------------------------------------------------+
//| ChartEvent function                                              |
//+------------------------------------------------------------------+
void OnChartEvent(const int32_t id,
                  const long &lparam,
                  const double &dparam,
                  const string &sparam) {
//---

}

// 处理包含关系的函数
void ProcessInclusion(const datetime &time[], const double &high[], const double &low[], int start, int total) {
   ArrayFree(cleanedBars);
   if(total < 2) return;

// 1. 初始化第一根
   CustomBar firstBar;
   firstBar.high = high[0];
   firstBar.low = low[0];
   firstBar.time = time[0];
   firstBar.direction = 1; // 初始方向暂定为上
   firstBar.original_index = 0;

   ArrayResize(cleanedBars, 1);
   cleanedBars[0] = firstBar;

   for(int i = start + 1; i < total; i++) {
      int last = ArraySize(cleanedBars) - 1;

      // 判断包含（无论是左包右还是右包左）
      bool isIncluded = (high[i] <= cleanedBars[last].high && low[i] >= cleanedBars[last].low) ||
                        (high[i] >= cleanedBars[last].high && low[i] <= cleanedBars[last].low);

      if(isIncluded) {
         // 按照当前方向合并
         if(cleanedBars[last].direction == 1) { // 向上趋势
            cleanedBars[last].high = MathMax(high[i], cleanedBars[last].high);
            cleanedBars[last].low  = MathMax(low[i],  cleanedBars[last].low);

            if(high[i] >= cleanedBars[last].high) {
               cleanedBars[last].time = time[i];           // 更新时间戳到新K线
               cleanedBars[last].original_index = i;        // 更新原始索引
            }
         } else { // 向下趋势
            cleanedBars[last].high = MathMin(high[i], cleanedBars[last].high);
            cleanedBars[last].low  = MathMin(low[i],  cleanedBars[last].low);
            if(low[i] <= cleanedBars[last].low) {
               cleanedBars[last].time = time[i];           // 更新时间戳到新K线
               cleanedBars[last].original_index = i;        // 更新原始索引
            }
         }
      } else {
         // 不包含，创建新标准线
         CustomBar nextBar;
         nextBar.high = high[i];
         nextBar.low = low[i];
         nextBar.time = time[i];
         nextBar.original_index = i;

         // 根据与前一根的关系确定新方向
         if(nextBar.high > cleanedBars[last].high) nextBar.direction = 1;
         else if(nextBar.low < cleanedBars[last].low) nextBar.direction = -1;
         else nextBar.direction = cleanedBars[last].direction; // 极端情况下延续前向

         ArrayResize(cleanedBars, last + 2);
         cleanedBars[last + 1] = nextBar;
      }
   }
}

//+------------------------------------------------------------------+
//|识别分型                                                           |
//+------------------------------------------------------------------+
void IdentifyFractals() {
   ArrayFree(allFractals);
   int total = ArraySize(cleanedBars);
   if(total < 3) return;

   for(int i = 1; i < total - 1; i++) {
      // 顶分型判断
      if(cleanedBars[i].high > cleanedBars[i-1].high && cleanedBars[i].high > cleanedBars[i+1].high) {
         FractalPoint fp;
         fp.type = FRACTAL_TOP;
         fp.price = cleanedBars[i].high;
         fp.time = cleanedBars[i].time;
         fp.bar_index = i;
         fp.orig_index = cleanedBars[i].original_index;

         ArrayResize(allFractals, ArraySize(allFractals) + 1);
         allFractals[ArraySize(allFractals) - 1] = fp;
      }
      // 底分型判断
      else if(cleanedBars[i].low < cleanedBars[i-1].low && cleanedBars[i].low < cleanedBars[i+1].low) {
         FractalPoint fp;
         fp.type = FRACTAL_BOTTOM;
         fp.price = cleanedBars[i].low;
         fp.time = cleanedBars[i].time;
         fp.bar_index = i;
         fp.orig_index = cleanedBars[i].original_index;

         ArrayResize(allFractals, ArraySize(allFractals) + 1);
         allFractals[ArraySize(allFractals) - 1] = fp;
      }
   }
}

//+------------------------------------------------------------------+
//| 绘制分型点                                                         |
//+------------------------------------------------------------------+
void PlotFractals() {
   ObjectsDeleteAll(0, "ChanFrac_");
   for(int i = 0; i < ArraySize(allFractals); i++) {
      string name = "ChanFrac_" + (string)i;
      ObjectCreate(0, name, OBJ_ARROW, 0, allFractals[i].time, allFractals[i].price);

      if(allFractals[i].type == FRACTAL_TOP) {
         ObjectSetInteger(0, name, OBJPROP_ARROWCODE, 242); // 向下箭头
         ObjectSetInteger(0, name, OBJPROP_COLOR, clrRed);
         // 关键修复：顶分型锚点在下，图标就会显示在价格上方
         ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_BOTTOM);
      } else {
         ObjectSetInteger(0, name, OBJPROP_ARROWCODE, 241); // 向上箭头
         ObjectSetInteger(0, name, OBJPROP_COLOR, clrLime);
         // 关键修复：底分型锚点在上，图标就会显示在价格下方
         ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_TOP);
      }
   }
}

//+------------------------------------------------------------------+
//| 识别笔                                                            |
//+------------------------------------------------------------------+
void IdentifyStrokes() {
   ArrayFree(allStrokes);
   int fTotal = ArraySize(allFractals);
   if(fTotal < 2) return;

   for(int i = 0; i < fTotal; i++) {
      int sTotal = ArraySize(allStrokes);
      FractalPoint curF = allFractals[i];

      if(sTotal == 0) {
         // 初始化第一点
         AddStrokePoint(curF);
         continue;
      }

      StrokePoint lastS = allStrokes[sTotal - 1];

      // 1. 同性分型处理：如果有更极端的点，直接替换
      if(curF.type == lastS.type) {
         if((curF.type == FRACTAL_TOP && curF.price > lastS.price) ||
               (curF.type == FRACTAL_BOTTOM && curF.price < lastS.price)) {
            allStrokes[sTotal - 1].price = curF.price;
            allStrokes[sTotal - 1].time = curF.time;
         }
         continue;
      }

      // 2. 异性分型处理：检查是否满足 5 根标准 K 线（间隔 > 3 根）
      // 我们通过在 cleanedBars 中的索引差来判断逻辑距离
      // 找到 lastS 对应的分型在 allFractals 中的原始 bar_index
      int lastBarIdx = -1;
      // 简单起见，我们在 FractalPoint 中保存了 bar_index [cite: 11]
      for(int j = i - 1; j >= 0; j--) {
         if(allFractals[j].time == lastS.time) {
            lastBarIdx = allFractals[j].bar_index;
            break;
         }
      }

      if(MathAbs(curF.bar_index - lastBarIdx) >= 4) { // 间隔至少 3 根，总计 5 根
         AddStrokePoint(curF);
      }
   }
}

//+------------------------------------------------------------------+
//| 添加一笔                                                          |
//+------------------------------------------------------------------+
void AddStrokePoint(FractalPoint &fp) {
   int size = ArraySize(allStrokes);
   ArrayResize(allStrokes, size + 1);
   allStrokes[size].type = fp.type;
   allStrokes[size].price = fp.price;
   allStrokes[size].time = fp.time;
}

//+------------------------------------------------------------------+
//| 绘制笔                                                            |
//+------------------------------------------------------------------+
void PlotStrokes() {
   ObjectsDeleteAll(0, "ChanStroke_");
   if(!InpShowStroke) return;

   for(int i = 1; i < ArraySize(allStrokes); i++) {
      string name = "ChanStroke_" + (string)i;
      ObjectCreate(0, name, OBJ_TREND, 0, allStrokes[i-1].time, allStrokes[i-1].price, allStrokes[i].time, allStrokes[i].price);
      ObjectSetInteger(0, name, OBJPROP_COLOR, InpStrokeColor);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false); // 关闭射线
   }
}

//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void IdentifySegments() {
   ArrayFree(allSegments);
   int sTotal = ArraySize(allStrokes);
   if(sTotal < 3) return;

// 1. 提取特征序列
   FeatureElement elements[];
   for(int i = 1; i < sTotal; i++) {
      int sz = ArraySize(elements);
      ArrayResize(elements, sz + 1);

      elements[sz].high = MathMax(allStrokes[i-1].price, allStrokes[i].price);
      elements[sz].low  = MathMin(allStrokes[i-1].price, allStrokes[i].price);

      // 精准记录：高点在哪一笔，低点在哪一笔
      if(allStrokes[i].price > allStrokes[i-1].price) { // 向上笔
         elements[sz].top_idx = i;
         elements[sz].bottom_idx = i-1;
      } else { // 向下笔
         elements[sz].top_idx = i-1;
         elements[sz].bottom_idx = i;
      }
      elements[sz].time = allStrokes[i].time;
   }

// 2. 特征序列包含处理
   FeatureElement cleanedElements[];
   ProcessFeatureInclusion_V2(elements, cleanedElements); // 使用修正后的包含函数

// 3. 严格顶底交替识别
// 初始起点
   AddSegmentPoint(allStrokes[0].price, allStrokes[0].time, 0);
   for(int i = 1; i < ArraySize(cleanedElements) - 1; i++) {
      int last = ArraySize(allSegments) - 1;
      ENUM_FRACTAL_TYPE lastType = allStrokes[allSegments[last].stroke_index].type;
      // --- 识别顶分型 ---
      if(cleanedElements[i].high > cleanedElements[i-1].high && cleanedElements[i].high > cleanedElements[i+1].high) {
         int sIdx = cleanedElements[i].top_idx; // 必须取顶索引
         double curPrice = allStrokes[sIdx].price;
         datetime curTime = allStrokes[sIdx].time;

         if(lastType == FRACTAL_TOP) { // 连续顶，取高者合并
            if(curPrice > allSegments[last].price) {
               allSegments[last].price = curPrice;
               allSegments[last].time = curTime;
               allSegments[last].stroke_index = sIdx;
            }
         } else { // 之前是底，现在是顶，符合交替
            AddSegmentPoint(curPrice, curTime, sIdx);
         }
      }
      // --- 识别底分型 ---
      else if(cleanedElements[i].low < cleanedElements[i-1].low && cleanedElements[i].low < cleanedElements[i+1].low) {
         int sIdx = cleanedElements[i].bottom_idx; // 必须取底索引
         double curPrice = allStrokes[sIdx].price;
         datetime curTime = allStrokes[sIdx].time;

         if(lastType == FRACTAL_BOTTOM) { // 连续底，取低者合并
            if(curPrice < allSegments[last].price) {
               allSegments[last].price = curPrice;
               allSegments[last].time = curTime;
               allSegments[last].stroke_index = sIdx;
            }
         } else { // 之前是顶，现在是底，符合交替
            AddSegmentPoint(curPrice, curTime, sIdx);
         }
      }
   }

// 4. 确保最后一笔始终连上线段
   int lastS = sTotal - 1;
   int lastL = ArraySize(allSegments) - 1;
   if(allStrokes[lastS].type == allStrokes[allSegments[lastL].stroke_index].type) {
      allSegments[lastL].price = allStrokes[lastS].price;
      allSegments[lastL].time = allStrokes[lastS].time;
      allSegments[lastL].stroke_index = lastS;
   } else {
      AddSegmentPoint(allStrokes[lastS].price, allStrokes[lastS].time, lastS);
   }
}

//--- 特征序列包含处理函数
void ProcessFeatureInclusion_V2(const FeatureElement &src[], FeatureElement &dst[]) {
   int total = ArraySize(src);
   if(total == 0) return;

   ArrayResize(dst, 1);
   dst[0] = src[0];
   int dir = (total > 1 && src[1].high > src[0].high) ? 1 : -1;

   for(int i = 1; i < total; i++) {
      int last = ArraySize(dst) - 1;
      bool isIncluded = (src[i].high <= dst[last].high && src[i].low >= dst[last].low) ||
                        (src[i].high >= dst[last].high && src[i].low <= dst[last].low);

      if(isIncluded) {
         if(dir == 1) { // 向上合并
            if(src[i].high > dst[last].high) dst[last].top_idx = src[i].top_idx;
            if(src[i].low > dst[last].low) dst[last].bottom_idx = src[i].bottom_idx;
            dst[last].high = MathMax(src[i].high, dst[last].high);
            dst[last].low  = MathMax(src[i].low, dst[last].low);
         } else { // 向下合并
            if(src[i].high < dst[last].high) dst[last].top_idx = src[i].top_idx;
            if(src[i].low < dst[last].low) dst[last].bottom_idx = src[i].bottom_idx;
            dst[last].high = MathMin(src[i].high, dst[last].high);
            dst[last].low  = MathMin(src[i].low, dst[last].low);
         }
      } else {
         int sz = ArraySize(dst);
         ArrayResize(dst, sz + 1);
         dst[sz] = src[i];
         dir = (dst[sz].high > dst[sz-1].high) ? 1 : -1;
      }
   }
}
//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void AddSegmentPoint(double price, datetime time, int sIdx) {
   int size = ArraySize(allSegments);
   ArrayResize(allSegments, size + 1);
   allSegments[size].price = price;
   allSegments[size].time = time;
   allSegments[size].stroke_index = sIdx;
}

//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void PlotSegments() {
   ObjectsDeleteAll(0, "ChanSegment_");
   if(!InpShowSegment) return; // 对应你的输入参数 [cite: 5]

   for(int i = 1; i < ArraySize(allSegments); i++) {
      string name = "ChanSegment_" + (string)i;
      ObjectCreate(0, name, OBJ_TREND, 0, allSegments[i-1].time, allSegments[i-1].price, allSegments[i].time, allSegments[i].price);
      ObjectSetInteger(0, name, OBJPROP_COLOR, InpSegmentColor); // 使用参数颜色 [cite: 7]
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 4); // 线段加粗
      ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   }
}

//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void IdentifyCentrals() {
   ArrayFree(allCentrals);
   int totalPoints = (InpCentralLevel == LEVEL_STROKE) ? ArraySize(allStrokes) : ArraySize(allSegments);
   
   // 至少需要 5 个点才能形成：1根进入段 + 3根重叠段 = 4根线段
   if(totalPoints < 5) return; 

   int i = 1; // 从第一根线段（点0到点1）开始作为进入段
   while(i < totalPoints - 3) {
      double p[5];
      datetime t[5];

      // 提取连续 5 个点 (形成 4 段走势)
      for(int j=0; j<5; j++) {
         if(InpCentralLevel == LEVEL_STROKE) { p[j] = allStrokes[i+j-1].price; t[j] = allStrokes[i+j-1].time; }
         else { p[j] = allSegments[i+j-1].price; t[j] = allSegments[i+j-1].time; }
      }

      // 判断进入段方向 (点0 -> 点1)
      bool isUpEntry = (p[1] > p[0]); 
      
      // 根据你的逻辑：
      // 第二段(点1-点2)终点 p[2] 记录一端
      // 第三段(点2-点3)终点 p[3] 记录另一端
      // 第四段(点3-点4)必须与前两段有重叠
      
      double zg, zd;
      if(isUpEntry) {
         // 上升进入：p[2] 是回调低点(ZD), p[3] 是回升高点(ZG)
         zd = p[2];
         zg = p[3];
      } else {
         // 下降进入：p[2] 是回升高点(ZG), p[3] 是回调低点(ZD)
         zg = p[2];
         zd = p[3];
      }

      // 确保 zg 永远大于 zd (容错处理)
      double top = MathMax(zg, zd);
      double bottom = MathMin(zg, zd);

      // 检查第四段(p3-p4)是否与 [bottom, top] 区间有重叠
      double s4_high = MathMax(p[3], p[4]);
      double s4_low  = MathMin(p[3], p[4]);

      if(s4_low <= top && s4_high >= bottom) {
         // 中枢成立
         int csz = ArraySize(allCentrals);
         ArrayResize(allCentrals, csz + 1);
         allCentrals[csz].high  = top;
         allCentrals[csz].low   = bottom;
         allCentrals[csz].start = t[1]; // 中枢从进入段结束（第二段开始）计算
         allCentrals[csz].end   = t[4];

         // 维持逻辑：直到某一段完全脱离中枢
         int k = i + 4;
         while(k < totalPoints) {
            double pk_prev = (InpCentralLevel == LEVEL_STROKE) ? allStrokes[k-1].price : allSegments[k-1].price;
            double pk_curr = (InpCentralLevel == LEVEL_STROKE) ? allStrokes[k].price : allSegments[k].price;
            datetime tk_curr = (InpCentralLevel == LEVEL_STROKE) ? allStrokes[k].time : allSegments[k].time;

            if(MathMin(pk_prev, pk_curr) > top || MathMax(pk_prev, pk_curr) < bottom) {
               break; // 完全脱离
            } else {
               allCentrals[csz].end = tk_curr;
               k++;
            }
         }
         i = k; // 从破坏点开始寻找下一个进入段
      } else {
         i++; // 不构成中枢，向后移动一格
      }
   }
}

//+------------------------------------------------------------------+
//|                                                                  |
//+------------------------------------------------------------------+
void PlotCentrals() {
   ObjectsDeleteAll(0, "ChanCent_");
   if(!InpShowCentral) return;

   for(int i = 0; i < ArraySize(allCentrals); i++) {
      string name = "ChanCent_" + (string)i + "_" + (string)InpCentralLevel;
      
      if(ObjectCreate(0, name, OBJ_RECTANGLE, 0, allCentrals[i].start, allCentrals[i].high, allCentrals[i].end, allCentrals[i].low)) {
         ObjectSetInteger(0, name, OBJPROP_COLOR, InpCentralColor);
         ObjectSetInteger(0, name, OBJPROP_FILL, true);
         ObjectSetInteger(0, name, OBJPROP_BACK, true); // 确保在背景
         ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
         // 设置透明度 (MQL5 颜色是 BGR 格式，如果要透明通常需要设置带背景的填充)
      }
   }
   ChartRedraw();
}
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
