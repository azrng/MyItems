import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// 弹簧驱动的模态底部弹层（design-system spring_physics：底部弹窗用弹簧动画）。
///
/// 来源：flutterpro.design/details/md/smooth-draggable-bottom-sheets 的
/// SpringSheetRoute 方案，按本仓库口径适配：遮罩暖棕 0x7334291A、
/// 表面 surfaceContainerLowest + 顶部圆角 28。
/// 弹层进入/退出走弹簧；拖拽直接驱动路由动画，松手时甩动速度带入弹簧，
/// 快速下甩顺滑关闭。小尺寸非滚动弹层用；全屏滚动内容不适用。
///
/// 通过 [showSpringBottomSheet] 使用；内容只带自身布局与 padding，
/// 表面（底色/圆角/Material）由 [SheetContainer] 统一提供。
Future<T?> showSpringBottomSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return Navigator.of(context).push(
    SpringSheetRoute<T>(
      builder: builder,
    ),
  );
}

/// 弹簧驱动的底部弹层路由。
class SpringSheetRoute<T> extends PopupRoute<T> {
  SpringSheetRoute({
    required this.builder,
    super.settings,
  });

  /// 弹层内容。
  final WidgetBuilder builder;

  // SwiftUI .smooth 弹簧的直白数值：临界阻尼，
  // stiffness = 4π²/duration²，进 300ms / 出 200ms。
  static const SpringDescription _enterSpring = SpringDescription(
    mass: 1,
    stiffness: 438.6,
    damping: 41.9,
  );
  static const SpringDescription _exitSpring = SpringDescription(
    mass: 1,
    stiffness: 987.0,
    damping: 62.8,
  );

  // 越过全开位置的拖拽阻力。
  static const double _overdragResistance = 100;

  // 松手关闭的阈值：甩速（弹层高度/秒）或停留位置（高度占比）。
  static const double _closeVelocity = 0.9;
  static const double _closePosition = 0.5;

  // 松手瞬间向下的速度（弹层高度/秒），从拖拽带入关闭弹簧。
  double? _releaseVelocity;

  bool _popped = false;

  // 暖盘遮罩色（与旧 showModalBottomSheet 口径一致）
  @override
  Color? get barrierColor => const Color(0x7334291A);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 200);

  // 遮罩透明度跟随截断后的动画值，拖过全开时遮罩曲线不出界；
  // 滑移位移读原始 controller。
  @override
  Animation<double>? get animation {
    final Animation<double>? raw = super.animation;
    if (raw == null) return null;

    return _ClampedAnimation(raw);
  }

  @override
  AnimationController createAnimationController() {
    return AnimationController.unbounded(
      duration: transitionDuration,
      reverseDuration: reverseTransitionDuration,
      vsync: navigator!,
    );
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    final double velocity = _releaseVelocity ?? 0;
    _releaseVelocity = null;

    return SpringSimulation(
      forward ? _enterSpring : _exitSpring,
      controller?.value ?? 0,
      forward ? 1 : 0,
      -velocity,
      snapToEnd: true,
    );
  }

  @override
  bool didPop(T? result) {
    _popped = true;

    return super.didPop(result);
  }

  void _dragBy(double relativeDelta) {
    if (_popped) return;

    final AnimationController controller = this.controller!;

    double delta = relativeDelta;
    if (controller.value > 1) {
      final double overshoot = controller.value - 1;
      delta *= 1 / (1 + overshoot * _overdragResistance);
    }
    controller.value -= delta;
  }

  void _endDrag(double relativeVelocity) {
    if (_popped) return;
    final AnimationController controller = this.controller!;
    final double value = controller.value;

    if (value > 1) {
      // 拖过全开：弹回，速度用与拖拽期相同的阻力衰减。
      final double overshoot = value - 1;
      final double damped =
          relativeVelocity / (1 + overshoot * _overdragResistance);
      controller.animateWith(
        SpringSimulation(_enterSpring, value, 1, -damped, snapToEnd: true),
      );

      return;
    }

    final bool close = switch (relativeVelocity) {
      > _closeVelocity => true,
      < -_closeVelocity => false,
      _ => value < _closePosition,
    };

    if (close) {
      _releaseVelocity = relativeVelocity;
      navigator?.pop();
    } else {
      controller.animateWith(
        SpringSimulation(
          _enterSpring,
          value,
          1,
          -relativeVelocity,
          snapToEnd: true,
        ),
      );
    }
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedBuilder(
        animation: controller!,
        builder: (context, child) {
          return FractionalTranslation(
            translation: Offset(0, 1 - controller!.value),
            child: child,
          );
        },
        child: Builder(
          builder: (context) {
            // 拖拽增量按弹层自身高度归一化：手势与路由动画共享同一坐标系。
            double height() => context.size?.height ?? 1;

            return GestureDetector(
              excludeFromSemantics: true,
              onVerticalDragUpdate: (details) {
                _dragBy(details.primaryDelta! / height());
              },
              onVerticalDragEnd: (details) {
                _endDrag(details.velocity.pixelsPerSecond.dy / height());
              },
              onVerticalDragCancel: () {
                _endDrag(0);
              },
              child: SizedBox(
                width: double.infinity,
                child: SheetContainer(
                  child: builder(context),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 弹层表面：surfaceContainerLowest 底 + 顶部 28 圆角，与旧 bottomSheet 主题一致。
class SheetContainer extends StatelessWidget {
  const SheetContainer({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(28),
        ),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          child: child,
        ),
      ),
    );
  }
}

/// 把 parent 的值截断到 0.0–1.0：模态遮罩等消费方不应看到超过全开的值。
class _ClampedAnimation extends Animation<double>
    with AnimationWithParentMixin<double> {
  _ClampedAnimation(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value => parent.value.clamp(0.0, 1.0);
}
