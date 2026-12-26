import { SymbolGlyphModifier } from '@kit.ArkUI';
import {
  BlurStrategy,
  HdsNavigationBackgroundStyle,
  HdsNavigationDividerStyle,
  HdsNavigationIconItemStyle,
  HdsNavigationIconOptions,
  HdsNavigationMenuContentOptions,
  HdsNavigationMenuItemOptions,
  HdsNavigationTitle,
  HdsNavigationTitleBarOptions,
  HdsNavigationTitleBarStyle,
  HdsNavigationTitleStyle,
  HdsTitleBarContentStyle,
  ScrollEffectOptions,
  ScrollEffectType,
  SystemMaterialParams,
  TextStyleMode,
  TitleBarContentOptions,
  TitleBarStyleOptions,
  hdsMaterial
} from '@kit.UIDesignKit';
import { BACKGROUND, INK, LINE, PRIMARY, SECONDARY } from './Theme';

export function iconMenu(icon: Resource, label: ResourceStr, action: () => void, enabled: boolean = true,
  componentId?: string): HdsNavigationMenuItemOptions {
  const content: HdsNavigationIconOptions = {
    icon: new SymbolGlyphModifier(icon).fontColor([INK]),
    label: label,
    action: action,
    isEnabled: enabled,
    componentId: componentId
  };
  const item: HdsNavigationMenuItemOptions = { content: content };
  return item;
}

export function textMenu(label: ResourceStr, action: () => void, componentId?: string,
  enabled: boolean = true): HdsNavigationMenuItemOptions {
  const content: HdsNavigationIconOptions = {
    label: label,
    type: TextStyleMode.NORMAL,
    action: action,
    componentId,
    isEnabled: enabled
  };
  const item: HdsNavigationMenuItemOptions = { content: content };
  return item;
}

export function pageTitleBar(titleText: ResourceStr, menu: HdsNavigationMenuItemOptions[] = [],
  immersive: boolean = false): HdsNavigationTitleBarOptions {
  const title: HdsNavigationTitle = { mainTitle: titleText };
  const menuContent: HdsNavigationMenuContentOptions = { value: menu, maxCount: 3 };
  const content: TitleBarContentOptions = { title: title, menu: menuContent };

  const titleStyle: HdsNavigationTitleStyle = {
    mainTitleColor: INK,
    subTitleColor: SECONDARY
  };
  const menuStyle: HdsNavigationIconItemStyle = {
    backgroundColor: Color.Transparent,
    iconColor: INK,
    textColor: INK
  };
  const backIconStyle: HdsNavigationIconItemStyle = {
    backgroundColor: Color.Transparent,
    iconColor: PRIMARY
  };
  const dividerStyle: HdsNavigationDividerStyle = { dividerColor: LINE };
  const contentStyle: HdsTitleBarContentStyle = {
    titleStyle: titleStyle,
    menuStyle: menuStyle,
    backIconStyle: backIconStyle,
    dividerStyle: dividerStyle
  };

  const backgroundStyle: HdsNavigationBackgroundStyle = {
    backgroundColor: immersive ? Color.Transparent : BACKGROUND
  };
  const originalStyle: HdsNavigationTitleBarStyle = {
    backgroundStyle: backgroundStyle,
    contentStyle: contentStyle
  };
  const scrollBackground: HdsNavigationBackgroundStyle = { backgroundColor: BACKGROUND };
  const scrollEffectStyle: HdsNavigationTitleBarStyle = {
    backgroundStyle: scrollBackground,
    contentStyle: contentStyle
  };
  const scrollEffectOpts: ScrollEffectOptions = {
    enableScrollEffect: true,
    scrollEffectType: immersive ? ScrollEffectType.IMMERSIVE_GRADIENT_BLUR : ScrollEffectType.GRADIENT_BLUR
  };
  const material: SystemMaterialParams = {
    materialType: hdsMaterial.MaterialType.ADAPTIVE,
    materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
  };
  const style: TitleBarStyleOptions = {
    blurStrategy: BlurStrategy.ADAPTIVE,
    scrollEffectOpts: scrollEffectOpts,
    originalStyle: originalStyle,
    scrollEffectStyle: scrollEffectStyle,
    systemMaterialEffect: material
  };

  const options: HdsNavigationTitleBarOptions = {
    avoidLayoutSafeArea: true,
    enableComponentSafeArea: true,
    content: content,
    style: style
  };
  return options;
}
