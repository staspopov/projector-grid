// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'projector_node.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ProjectorNode {

 String get id; String get name; String? get modelName;/// Runtime identity of this connection. Zero in configuration snapshots.
 int get connectionGeneration; String get ipAddress; ProjectorBrand get brand; int get port; String get login; String get password; double get x; double get y; PowerStatus get powerStatus; ShutterStatus get shutterStatus; ConnectionStatus get connectionStatus; String get serialNumber; String get runtime; String get intakeTemp; String get exhaustTemp; String get acVoltage; String get errors; String get input; String get signal; String? get lensThrowRatio;/// Number of currently operating lamps; -1 means telemetry is unknown.
 int get activeLamps; String? get groupId;
/// Create a copy of ProjectorNode
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ProjectorNodeCopyWith<ProjectorNode> get copyWith => _$ProjectorNodeCopyWithImpl<ProjectorNode>(this as ProjectorNode, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ProjectorNode&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.modelName, modelName) || other.modelName == modelName)&&(identical(other.connectionGeneration, connectionGeneration) || other.connectionGeneration == connectionGeneration)&&(identical(other.ipAddress, ipAddress) || other.ipAddress == ipAddress)&&(identical(other.brand, brand) || other.brand == brand)&&(identical(other.port, port) || other.port == port)&&(identical(other.login, login) || other.login == login)&&(identical(other.password, password) || other.password == password)&&(identical(other.x, x) || other.x == x)&&(identical(other.y, y) || other.y == y)&&(identical(other.powerStatus, powerStatus) || other.powerStatus == powerStatus)&&(identical(other.shutterStatus, shutterStatus) || other.shutterStatus == shutterStatus)&&(identical(other.connectionStatus, connectionStatus) || other.connectionStatus == connectionStatus)&&(identical(other.serialNumber, serialNumber) || other.serialNumber == serialNumber)&&(identical(other.runtime, runtime) || other.runtime == runtime)&&(identical(other.intakeTemp, intakeTemp) || other.intakeTemp == intakeTemp)&&(identical(other.exhaustTemp, exhaustTemp) || other.exhaustTemp == exhaustTemp)&&(identical(other.acVoltage, acVoltage) || other.acVoltage == acVoltage)&&(identical(other.errors, errors) || other.errors == errors)&&(identical(other.input, input) || other.input == input)&&(identical(other.signal, signal) || other.signal == signal)&&(identical(other.lensThrowRatio, lensThrowRatio) || other.lensThrowRatio == lensThrowRatio)&&(identical(other.activeLamps, activeLamps) || other.activeLamps == activeLamps)&&(identical(other.groupId, groupId) || other.groupId == groupId));
}


@override
int get hashCode => Object.hashAll([runtimeType,id,name,modelName,connectionGeneration,ipAddress,brand,port,login,password,x,y,powerStatus,shutterStatus,connectionStatus,serialNumber,runtime,intakeTemp,exhaustTemp,acVoltage,errors,input,signal,lensThrowRatio,activeLamps,groupId]);

@override
String toString() {
  return 'ProjectorNode(id: $id, name: $name, modelName: $modelName, connectionGeneration: $connectionGeneration, ipAddress: $ipAddress, brand: $brand, port: $port, login: $login, password: $password, x: $x, y: $y, powerStatus: $powerStatus, shutterStatus: $shutterStatus, connectionStatus: $connectionStatus, serialNumber: $serialNumber, runtime: $runtime, intakeTemp: $intakeTemp, exhaustTemp: $exhaustTemp, acVoltage: $acVoltage, errors: $errors, input: $input, signal: $signal, lensThrowRatio: $lensThrowRatio, activeLamps: $activeLamps, groupId: $groupId)';
}


}

/// @nodoc
abstract mixin class $ProjectorNodeCopyWith<$Res>  {
  factory $ProjectorNodeCopyWith(ProjectorNode value, $Res Function(ProjectorNode) _then) = _$ProjectorNodeCopyWithImpl;
@useResult
$Res call({
 String id, String name, String? modelName, int connectionGeneration, String ipAddress, ProjectorBrand brand, int port, String login, String password, double x, double y, PowerStatus powerStatus, ShutterStatus shutterStatus, ConnectionStatus connectionStatus, String serialNumber, String runtime, String intakeTemp, String exhaustTemp, String acVoltage, String errors, String input, String signal, String? lensThrowRatio, int activeLamps, String? groupId
});




}
/// @nodoc
class _$ProjectorNodeCopyWithImpl<$Res>
    implements $ProjectorNodeCopyWith<$Res> {
  _$ProjectorNodeCopyWithImpl(this._self, this._then);

  final ProjectorNode _self;
  final $Res Function(ProjectorNode) _then;

/// Create a copy of ProjectorNode
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? modelName = freezed,Object? connectionGeneration = null,Object? ipAddress = null,Object? brand = null,Object? port = null,Object? login = null,Object? password = null,Object? x = null,Object? y = null,Object? powerStatus = null,Object? shutterStatus = null,Object? connectionStatus = null,Object? serialNumber = null,Object? runtime = null,Object? intakeTemp = null,Object? exhaustTemp = null,Object? acVoltage = null,Object? errors = null,Object? input = null,Object? signal = null,Object? lensThrowRatio = freezed,Object? activeLamps = null,Object? groupId = freezed,}) {
  return _then(_self.copyWith(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,modelName: freezed == modelName ? _self.modelName : modelName // ignore: cast_nullable_to_non_nullable
as String?,connectionGeneration: null == connectionGeneration ? _self.connectionGeneration : connectionGeneration // ignore: cast_nullable_to_non_nullable
as int,ipAddress: null == ipAddress ? _self.ipAddress : ipAddress // ignore: cast_nullable_to_non_nullable
as String,brand: null == brand ? _self.brand : brand // ignore: cast_nullable_to_non_nullable
as ProjectorBrand,port: null == port ? _self.port : port // ignore: cast_nullable_to_non_nullable
as int,login: null == login ? _self.login : login // ignore: cast_nullable_to_non_nullable
as String,password: null == password ? _self.password : password // ignore: cast_nullable_to_non_nullable
as String,x: null == x ? _self.x : x // ignore: cast_nullable_to_non_nullable
as double,y: null == y ? _self.y : y // ignore: cast_nullable_to_non_nullable
as double,powerStatus: null == powerStatus ? _self.powerStatus : powerStatus // ignore: cast_nullable_to_non_nullable
as PowerStatus,shutterStatus: null == shutterStatus ? _self.shutterStatus : shutterStatus // ignore: cast_nullable_to_non_nullable
as ShutterStatus,connectionStatus: null == connectionStatus ? _self.connectionStatus : connectionStatus // ignore: cast_nullable_to_non_nullable
as ConnectionStatus,serialNumber: null == serialNumber ? _self.serialNumber : serialNumber // ignore: cast_nullable_to_non_nullable
as String,runtime: null == runtime ? _self.runtime : runtime // ignore: cast_nullable_to_non_nullable
as String,intakeTemp: null == intakeTemp ? _self.intakeTemp : intakeTemp // ignore: cast_nullable_to_non_nullable
as String,exhaustTemp: null == exhaustTemp ? _self.exhaustTemp : exhaustTemp // ignore: cast_nullable_to_non_nullable
as String,acVoltage: null == acVoltage ? _self.acVoltage : acVoltage // ignore: cast_nullable_to_non_nullable
as String,errors: null == errors ? _self.errors : errors // ignore: cast_nullable_to_non_nullable
as String,input: null == input ? _self.input : input // ignore: cast_nullable_to_non_nullable
as String,signal: null == signal ? _self.signal : signal // ignore: cast_nullable_to_non_nullable
as String,lensThrowRatio: freezed == lensThrowRatio ? _self.lensThrowRatio : lensThrowRatio // ignore: cast_nullable_to_non_nullable
as String?,activeLamps: null == activeLamps ? _self.activeLamps : activeLamps // ignore: cast_nullable_to_non_nullable
as int,groupId: freezed == groupId ? _self.groupId : groupId // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}

}


/// Adds pattern-matching-related methods to [ProjectorNode].
extension ProjectorNodePatterns on ProjectorNode {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ProjectorNode value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ProjectorNode() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ProjectorNode value)  $default,){
final _that = this;
switch (_that) {
case _ProjectorNode():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ProjectorNode value)?  $default,){
final _that = this;
switch (_that) {
case _ProjectorNode() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String name,  String? modelName,  int connectionGeneration,  String ipAddress,  ProjectorBrand brand,  int port,  String login,  String password,  double x,  double y,  PowerStatus powerStatus,  ShutterStatus shutterStatus,  ConnectionStatus connectionStatus,  String serialNumber,  String runtime,  String intakeTemp,  String exhaustTemp,  String acVoltage,  String errors,  String input,  String signal,  String? lensThrowRatio,  int activeLamps,  String? groupId)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ProjectorNode() when $default != null:
return $default(_that.id,_that.name,_that.modelName,_that.connectionGeneration,_that.ipAddress,_that.brand,_that.port,_that.login,_that.password,_that.x,_that.y,_that.powerStatus,_that.shutterStatus,_that.connectionStatus,_that.serialNumber,_that.runtime,_that.intakeTemp,_that.exhaustTemp,_that.acVoltage,_that.errors,_that.input,_that.signal,_that.lensThrowRatio,_that.activeLamps,_that.groupId);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String name,  String? modelName,  int connectionGeneration,  String ipAddress,  ProjectorBrand brand,  int port,  String login,  String password,  double x,  double y,  PowerStatus powerStatus,  ShutterStatus shutterStatus,  ConnectionStatus connectionStatus,  String serialNumber,  String runtime,  String intakeTemp,  String exhaustTemp,  String acVoltage,  String errors,  String input,  String signal,  String? lensThrowRatio,  int activeLamps,  String? groupId)  $default,) {final _that = this;
switch (_that) {
case _ProjectorNode():
return $default(_that.id,_that.name,_that.modelName,_that.connectionGeneration,_that.ipAddress,_that.brand,_that.port,_that.login,_that.password,_that.x,_that.y,_that.powerStatus,_that.shutterStatus,_that.connectionStatus,_that.serialNumber,_that.runtime,_that.intakeTemp,_that.exhaustTemp,_that.acVoltage,_that.errors,_that.input,_that.signal,_that.lensThrowRatio,_that.activeLamps,_that.groupId);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String name,  String? modelName,  int connectionGeneration,  String ipAddress,  ProjectorBrand brand,  int port,  String login,  String password,  double x,  double y,  PowerStatus powerStatus,  ShutterStatus shutterStatus,  ConnectionStatus connectionStatus,  String serialNumber,  String runtime,  String intakeTemp,  String exhaustTemp,  String acVoltage,  String errors,  String input,  String signal,  String? lensThrowRatio,  int activeLamps,  String? groupId)?  $default,) {final _that = this;
switch (_that) {
case _ProjectorNode() when $default != null:
return $default(_that.id,_that.name,_that.modelName,_that.connectionGeneration,_that.ipAddress,_that.brand,_that.port,_that.login,_that.password,_that.x,_that.y,_that.powerStatus,_that.shutterStatus,_that.connectionStatus,_that.serialNumber,_that.runtime,_that.intakeTemp,_that.exhaustTemp,_that.acVoltage,_that.errors,_that.input,_that.signal,_that.lensThrowRatio,_that.activeLamps,_that.groupId);case _:
  return null;

}
}

}

/// @nodoc


class _ProjectorNode implements ProjectorNode {
  const _ProjectorNode({required this.id, required this.name, this.modelName, this.connectionGeneration = 0, required this.ipAddress, this.brand = ProjectorBrand.panasonic, this.port = 1024, this.login = 'admin1', this.password = 'panasonic', required this.x, required this.y, this.powerStatus = PowerStatus.standby, this.shutterStatus = ShutterStatus.closed, this.connectionStatus = ConnectionStatus.offline, this.serialNumber = '-', this.runtime = '-', this.intakeTemp = '-', this.exhaustTemp = '-', this.acVoltage = '-', this.errors = '-', this.input = '-', this.signal = '-', this.lensThrowRatio, this.activeLamps = -1, this.groupId});
  

@override final  String id;
@override final  String name;
@override final  String? modelName;
/// Runtime identity of this connection. Zero in configuration snapshots.
@override@JsonKey() final  int connectionGeneration;
@override final  String ipAddress;
@override@JsonKey() final  ProjectorBrand brand;
@override@JsonKey() final  int port;
@override@JsonKey() final  String login;
@override@JsonKey() final  String password;
@override final  double x;
@override final  double y;
@override@JsonKey() final  PowerStatus powerStatus;
@override@JsonKey() final  ShutterStatus shutterStatus;
@override@JsonKey() final  ConnectionStatus connectionStatus;
@override@JsonKey() final  String serialNumber;
@override@JsonKey() final  String runtime;
@override@JsonKey() final  String intakeTemp;
@override@JsonKey() final  String exhaustTemp;
@override@JsonKey() final  String acVoltage;
@override@JsonKey() final  String errors;
@override@JsonKey() final  String input;
@override@JsonKey() final  String signal;
@override final  String? lensThrowRatio;
/// Number of currently operating lamps; -1 means telemetry is unknown.
@override@JsonKey() final  int activeLamps;
@override final  String? groupId;

/// Create a copy of ProjectorNode
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ProjectorNodeCopyWith<_ProjectorNode> get copyWith => __$ProjectorNodeCopyWithImpl<_ProjectorNode>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is _ProjectorNode&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&(identical(other.modelName, modelName) || other.modelName == modelName)&&(identical(other.connectionGeneration, connectionGeneration) || other.connectionGeneration == connectionGeneration)&&(identical(other.ipAddress, ipAddress) || other.ipAddress == ipAddress)&&(identical(other.brand, brand) || other.brand == brand)&&(identical(other.port, port) || other.port == port)&&(identical(other.login, login) || other.login == login)&&(identical(other.password, password) || other.password == password)&&(identical(other.x, x) || other.x == x)&&(identical(other.y, y) || other.y == y)&&(identical(other.powerStatus, powerStatus) || other.powerStatus == powerStatus)&&(identical(other.shutterStatus, shutterStatus) || other.shutterStatus == shutterStatus)&&(identical(other.connectionStatus, connectionStatus) || other.connectionStatus == connectionStatus)&&(identical(other.serialNumber, serialNumber) || other.serialNumber == serialNumber)&&(identical(other.runtime, runtime) || other.runtime == runtime)&&(identical(other.intakeTemp, intakeTemp) || other.intakeTemp == intakeTemp)&&(identical(other.exhaustTemp, exhaustTemp) || other.exhaustTemp == exhaustTemp)&&(identical(other.acVoltage, acVoltage) || other.acVoltage == acVoltage)&&(identical(other.errors, errors) || other.errors == errors)&&(identical(other.input, input) || other.input == input)&&(identical(other.signal, signal) || other.signal == signal)&&(identical(other.lensThrowRatio, lensThrowRatio) || other.lensThrowRatio == lensThrowRatio)&&(identical(other.activeLamps, activeLamps) || other.activeLamps == activeLamps)&&(identical(other.groupId, groupId) || other.groupId == groupId));
}


@override
int get hashCode => Object.hashAll([runtimeType,id,name,modelName,connectionGeneration,ipAddress,brand,port,login,password,x,y,powerStatus,shutterStatus,connectionStatus,serialNumber,runtime,intakeTemp,exhaustTemp,acVoltage,errors,input,signal,lensThrowRatio,activeLamps,groupId]);

@override
String toString() {
  return 'ProjectorNode(id: $id, name: $name, modelName: $modelName, connectionGeneration: $connectionGeneration, ipAddress: $ipAddress, brand: $brand, port: $port, login: $login, password: $password, x: $x, y: $y, powerStatus: $powerStatus, shutterStatus: $shutterStatus, connectionStatus: $connectionStatus, serialNumber: $serialNumber, runtime: $runtime, intakeTemp: $intakeTemp, exhaustTemp: $exhaustTemp, acVoltage: $acVoltage, errors: $errors, input: $input, signal: $signal, lensThrowRatio: $lensThrowRatio, activeLamps: $activeLamps, groupId: $groupId)';
}


}

/// @nodoc
abstract mixin class _$ProjectorNodeCopyWith<$Res> implements $ProjectorNodeCopyWith<$Res> {
  factory _$ProjectorNodeCopyWith(_ProjectorNode value, $Res Function(_ProjectorNode) _then) = __$ProjectorNodeCopyWithImpl;
@override @useResult
$Res call({
 String id, String name, String? modelName, int connectionGeneration, String ipAddress, ProjectorBrand brand, int port, String login, String password, double x, double y, PowerStatus powerStatus, ShutterStatus shutterStatus, ConnectionStatus connectionStatus, String serialNumber, String runtime, String intakeTemp, String exhaustTemp, String acVoltage, String errors, String input, String signal, String? lensThrowRatio, int activeLamps, String? groupId
});




}
/// @nodoc
class __$ProjectorNodeCopyWithImpl<$Res>
    implements _$ProjectorNodeCopyWith<$Res> {
  __$ProjectorNodeCopyWithImpl(this._self, this._then);

  final _ProjectorNode _self;
  final $Res Function(_ProjectorNode) _then;

/// Create a copy of ProjectorNode
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? modelName = freezed,Object? connectionGeneration = null,Object? ipAddress = null,Object? brand = null,Object? port = null,Object? login = null,Object? password = null,Object? x = null,Object? y = null,Object? powerStatus = null,Object? shutterStatus = null,Object? connectionStatus = null,Object? serialNumber = null,Object? runtime = null,Object? intakeTemp = null,Object? exhaustTemp = null,Object? acVoltage = null,Object? errors = null,Object? input = null,Object? signal = null,Object? lensThrowRatio = freezed,Object? activeLamps = null,Object? groupId = freezed,}) {
  return _then(_ProjectorNode(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,modelName: freezed == modelName ? _self.modelName : modelName // ignore: cast_nullable_to_non_nullable
as String?,connectionGeneration: null == connectionGeneration ? _self.connectionGeneration : connectionGeneration // ignore: cast_nullable_to_non_nullable
as int,ipAddress: null == ipAddress ? _self.ipAddress : ipAddress // ignore: cast_nullable_to_non_nullable
as String,brand: null == brand ? _self.brand : brand // ignore: cast_nullable_to_non_nullable
as ProjectorBrand,port: null == port ? _self.port : port // ignore: cast_nullable_to_non_nullable
as int,login: null == login ? _self.login : login // ignore: cast_nullable_to_non_nullable
as String,password: null == password ? _self.password : password // ignore: cast_nullable_to_non_nullable
as String,x: null == x ? _self.x : x // ignore: cast_nullable_to_non_nullable
as double,y: null == y ? _self.y : y // ignore: cast_nullable_to_non_nullable
as double,powerStatus: null == powerStatus ? _self.powerStatus : powerStatus // ignore: cast_nullable_to_non_nullable
as PowerStatus,shutterStatus: null == shutterStatus ? _self.shutterStatus : shutterStatus // ignore: cast_nullable_to_non_nullable
as ShutterStatus,connectionStatus: null == connectionStatus ? _self.connectionStatus : connectionStatus // ignore: cast_nullable_to_non_nullable
as ConnectionStatus,serialNumber: null == serialNumber ? _self.serialNumber : serialNumber // ignore: cast_nullable_to_non_nullable
as String,runtime: null == runtime ? _self.runtime : runtime // ignore: cast_nullable_to_non_nullable
as String,intakeTemp: null == intakeTemp ? _self.intakeTemp : intakeTemp // ignore: cast_nullable_to_non_nullable
as String,exhaustTemp: null == exhaustTemp ? _self.exhaustTemp : exhaustTemp // ignore: cast_nullable_to_non_nullable
as String,acVoltage: null == acVoltage ? _self.acVoltage : acVoltage // ignore: cast_nullable_to_non_nullable
as String,errors: null == errors ? _self.errors : errors // ignore: cast_nullable_to_non_nullable
as String,input: null == input ? _self.input : input // ignore: cast_nullable_to_non_nullable
as String,signal: null == signal ? _self.signal : signal // ignore: cast_nullable_to_non_nullable
as String,lensThrowRatio: freezed == lensThrowRatio ? _self.lensThrowRatio : lensThrowRatio // ignore: cast_nullable_to_non_nullable
as String?,activeLamps: null == activeLamps ? _self.activeLamps : activeLamps // ignore: cast_nullable_to_non_nullable
as int,groupId: freezed == groupId ? _self.groupId : groupId // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
