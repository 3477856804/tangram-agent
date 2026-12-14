import 'package:flutter/material.dart';

/// 全局路由观察器：主页面据此判断自身是否被二级页面覆盖，
/// 从而在 push 二级页面时隐藏固定在左上角的侧栏开关浮层。
final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();
